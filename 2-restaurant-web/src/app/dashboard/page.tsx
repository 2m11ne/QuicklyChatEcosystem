'use client'

import { FormEvent, useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '@/lib/supabase'

type Restaurant = {
  id: string
  name: string
  status: 'pending' | 'approved' | 'rejected' | 'suspended'
}

type OrderItem = {
  id: string
  product_name: string | null
  quantity: number
  unit_price: number
}

type Order = {
  id: string
  status: string
  total_amount: number
  delivery_fee: number
  delivery_address: string
  created_at: string
  estimated_prep_minutes: number | null
  order_items: OrderItem[]
}

const fieldClass = 'w-full rounded-xl border border-white/10 bg-black/40 px-4 py-3 text-white outline-none focus:border-[#20A477]'

export default function LiveOrdersPage() {
  const [restaurant, setRestaurant] = useState<Restaurant | null>(null)
  const [orders, setOrders] = useState<Order[]>([])
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [saving, setSaving] = useState<string | null>(null)
  const [error, setError] = useState('')
  const [newOrderNotice, setNewOrderNotice] = useState('')
  const [prepTimeInputs, setPrepTimeInputs] = useState<Record<string, string>>({})
  const [name, setName] = useState('')
  const [description, setDescription] = useState('')
  const [address, setAddress] = useState('')
  const [latitude, setLatitude] = useState('')
  const [longitude, setLongitude] = useState('')
  const seenPendingOrderIds = useRef<Set<string> | null>(null)

  const loadRestaurantAndOrders = useCallback(async () => {
    const { data: { user }, error: userError } = await supabase.auth.getUser()
    if (userError || !user) {
      setError(userError?.message ?? 'Your session expired. Please sign in again.')
      setLoading(false)
      return
    }

    const { data: restaurantData, error: restaurantError } = await supabase
      .from('restaurants')
      .select('id,name,status')
      .eq('owner_id', user.id)
      .limit(1)
      .maybeSingle()
    if (restaurantError) {
      setError(restaurantError.message)
      setLoading(false)
      return
    }
    if (!restaurantData) {
      setRestaurant(null)
      setOrders([])
      setLoading(false)
      return
    }

    const currentRestaurant = restaurantData as Restaurant
    setRestaurant(currentRestaurant)
    if (currentRestaurant.status !== 'approved') {
      setOrders([])
      setLoading(false)
      return
    }

    const { data, error: ordersError } = await supabase
      .from('orders')
      .select('id,status,total_amount,delivery_fee,delivery_address,created_at,estimated_prep_minutes,order_items(id,product_name,quantity,unit_price)')
      .eq('restaurant_id', currentRestaurant.id)
      .not('status', 'in', '("delivered","cancelled")')
      .order('created_at', { ascending: false })
    if (ordersError) setError(ordersError.message)
    else {
      const loadedOrders = (data ?? []) as unknown as Order[]
      const pendingIds = new Set(loadedOrders.filter((order) => order.status === 'pending').map((order) => order.id))
      const previousPendingIds = seenPendingOrderIds.current
      if (previousPendingIds) {
        const newOrderIds = [...pendingIds].filter((id) => !previousPendingIds.has(id))
        if (newOrderIds.length > 0) {
          setNewOrderNotice(
            `${newOrderIds.length} new order${newOrderIds.length === 1 ? '' : 's'} received. Review the pending order${newOrderIds.length === 1 ? '' : 's'} below.`,
          )
        }
      }
      seenPendingOrderIds.current = pendingIds
      setOrders(loadedOrders)
      setError('')
    }
    setLoading(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(loadRestaurantAndOrders)
    const channel = supabase
      .channel('restaurant-live-orders')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'orders' }, () => void loadRestaurantAndOrders())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [loadRestaurantAndOrders])

  const refreshOrders = async () => {
    setRefreshing(true)
    await loadRestaurantAndOrders()
    setRefreshing(false)
  }

  const createApplication = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    const lat = Number(latitude)
    const lng = Number(longitude)
    if (!Number.isFinite(lat) || lat < -90 || lat > 90 || !Number.isFinite(lng) || lng < -180 || lng > 180) {
      setError('Enter valid coordinates (latitude -90 to 90, longitude -180 to 180).')
      return
    }
    const { data: { user }, error: userError } = await supabase.auth.getUser()
    if (userError || !user) {
      setError(userError?.message ?? 'Please sign in again.')
      return
    }

    const { error: insertError } = await supabase.from('restaurants').insert({
      owner_id: user.id,
      name: name.trim(),
      description: description.trim(),
      address: address.trim(),
      location: { type: 'Point', coordinates: [lng, lat] },
      status: 'pending',
    })
    if (insertError) {
      setError(insertError.message)
      return
    }
    setLoading(true)
    await loadRestaurantAndOrders()
  }

  const updateOrderStatus = async (orderId: string, status: 'accepted' | 'cancelled' | 'preparing' | 'ready_for_pickup') => {
    setSaving(orderId)
    const { error: updateError } = await supabase.from('orders').update({ status }).eq('id', orderId)
    if (updateError) setError(updateError.message)
    else await loadRestaurantAndOrders()
    setSaving(null)
  }

  const updatePrepEstimate = async (orderId: string) => {
    const minutes = Number(prepTimeInputs[orderId] ?? '30')
    if (!Number.isInteger(minutes) || minutes < 5 || minutes > 240) {
      setError('Prep estimate must be a whole number between 5 and 240 minutes.')
      return
    }
    setSaving(orderId)
    setError('')
    const { error: updateError } = await supabase
      .from('orders')
      .update({ estimated_prep_minutes: minutes })
      .eq('id', orderId)
    if (updateError) setError(updateError.message)
    else await loadRestaurantAndOrders()
    setSaving(null)
  }

  if (loading) return <div className="p-10 text-center text-white/60">Loading your restaurant…</div>

  if (!restaurant) {
    return (
      <div className="p-6 md:p-10">
        <form onSubmit={createApplication} className="max-w-2xl space-y-5 rounded-3xl border border-white/10 bg-white/5 p-7 backdrop-blur-xl md:p-9">
          <div>
            <h2 className="text-2xl font-semibold">Register your restaurant</h2>
            <p className="mt-2 text-sm text-white/60">Your restaurant will be reviewed by the Quickly Chat team before customers can order.</p>
          </div>
          {error && <p role="alert" className="rounded-xl bg-red-500/10 p-3 text-sm text-red-200">{error}</p>}
          <label className="block text-sm text-white/70">Restaurant name<input required maxLength={100} value={name} onChange={(event) => setName(event.target.value)} className={`${fieldClass} mt-2`} /></label>
          <label className="block text-sm text-white/70">Description<textarea maxLength={1000} value={description} onChange={(event) => setDescription(event.target.value)} className={`${fieldClass} mt-2`} rows={3} /></label>
          <label className="block text-sm text-white/70">Street address<input required maxLength={250} value={address} onChange={(event) => setAddress(event.target.value)} className={`${fieldClass} mt-2`} /></label>
          <div className="grid gap-4 sm:grid-cols-2">
            <label className="block text-sm text-white/70">Latitude<input required type="number" step="any" min="-90" max="90" value={latitude} onChange={(event) => setLatitude(event.target.value)} className={`${fieldClass} mt-2`} placeholder="e.g. 36.8065" /></label>
            <label className="block text-sm text-white/70">Longitude<input required type="number" step="any" min="-180" max="180" value={longitude} onChange={(event) => setLongitude(event.target.value)} className={`${fieldClass} mt-2`} placeholder="e.g. 10.1815" /></label>
          </div>
          <p className="text-xs text-white/40">Coordinates are used to show your restaurant on the customer map.</p>
          <button className="rounded-xl bg-[#20A477] px-6 py-3 font-semibold text-white hover:bg-[#1a8a63]">Submit for review</button>
        </form>
      </div>
    )
  }

  if (restaurant.status !== 'approved') {
    return (
      <div className="p-6 md:p-10">
        <div className="max-w-2xl rounded-3xl border border-white/10 bg-white/5 p-8 backdrop-blur-xl">
          <h2 className="text-xl font-semibold">Application {restaurant.status}</h2>
          <p className="mt-3 text-white/60">
            {restaurant.status === 'pending'
              ? 'Your restaurant is waiting for admin approval. You will be able to manage your menu and accept orders once approved.'
              : 'Your restaurant application was not approved. Contact support if you believe this is a mistake.'}
          </p>
          {error && <p role="alert" className="mt-4 text-sm text-red-300">{error}</p>}
        </div>
      </div>
    )
  }

  return (
    <div className="space-y-6 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Live orders</h2>
          <p className="mt-1 text-sm text-white/55">Accept incoming orders and keep customers updated as you prepare them.</p>
        </div>
        <div className="flex items-center gap-3">
          <span className="inline-flex items-center gap-2 rounded-full border border-[#35D39A]/20 bg-[#35D39A]/10 px-3 py-2 text-xs font-medium text-[#9AF0CB]">
            <span className="h-1.5 w-1.5 rounded-full bg-[#35D39A]" />
            Live updates
          </span>
          <button type="button" disabled={refreshing} onClick={() => void refreshOrders()} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
            {refreshing ? 'Refreshing…' : 'Refresh'}
          </button>
        </div>
      </div>
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">Could not complete the request: {error}</p>}
      {newOrderNotice && (
        <p role="status" aria-live="polite" className="flex items-center justify-between gap-4 rounded-xl border border-[#20A477]/20 bg-[#20A477]/10 p-4 text-[#9AF0CB]">
          <span>{newOrderNotice}</span>
          <button type="button" onClick={() => setNewOrderNotice('')} className="shrink-0 text-sm underline underline-offset-2">Dismiss</button>
        </p>
      )}
      {orders.length === 0 ? (
        <div className="flex min-h-64 flex-col items-center justify-center rounded-3xl border border-white/10 bg-white/5 p-8 text-center backdrop-blur-xl">
          <h2 className="text-xl font-semibold">No active orders</h2>
          <p className="mt-2 text-white/60">New customer orders will appear here in real time.</p>
        </div>
      ) : (
        <div className="grid grid-cols-1 gap-6 xl:grid-cols-2">
          {orders.map((order) => {
            const nextAction = order.status === 'pending'
              ? { status: 'accepted' as const, label: 'Accept order' }
              : order.status === 'accepted'
                ? { status: 'preparing' as const, label: 'Start preparing' }
                : order.status === 'preparing'
                  ? { status: 'ready_for_pickup' as const, label: 'Ready for pickup' }
                  : null
            return (
              <article key={order.id} className="rounded-3xl border border-white/10 bg-white/5 p-6 shadow-xl backdrop-blur-xl">
                <div className="mb-5 flex flex-wrap items-start justify-between gap-3">
                  <div>
                    <h2 className="font-semibold">Order #{order.id.slice(0, 8)}</h2>
                    <p className="mt-1 text-sm text-white/50">{new Date(order.created_at).toLocaleString()}</p>
                  </div>
                  <span className="rounded-full bg-[#20A477]/20 px-3 py-1 text-xs font-bold text-[#20A477]">{order.status.replaceAll('_', ' ').toUpperCase()}</span>
                </div>
                <p className="mb-4 text-sm text-white/60">Deliver to: {order.delivery_address}</p>
                <div className="mb-4 flex flex-wrap items-end gap-3 rounded-xl border border-white/10 bg-black/20 p-4">
                  <label className="flex-1 text-xs text-white/60">
                    Prep estimate (minutes)
                    <input
                      type="number"
                      min="5"
                      max="240"
                      step="1"
                      value={prepTimeInputs[order.id] ?? String(order.estimated_prep_minutes ?? 30)}
                      onChange={(event) => setPrepTimeInputs((current) => ({ ...current, [order.id]: event.target.value }))}
                      className={`${fieldClass} mt-2`}
                    />
                  </label>
                  <button
                    type="button"
                    disabled={saving === order.id}
                    onClick={() => void updatePrepEstimate(order.id)}
                    className="rounded-xl border border-white/15 px-4 py-3 text-sm font-medium text-white/80 hover:bg-white/10 disabled:opacity-50"
                  >
                    {saving === order.id ? 'Saving…' : 'Save estimate'}
                  </button>
                  {order.estimated_prep_minutes != null && (
                    <p className="w-full text-xs text-white/45">Current estimate: about {order.estimated_prep_minutes} minutes</p>
                  )}
                </div>
                <ul className="space-y-2 border-t border-white/10 py-4">
                  {order.order_items.map((item) => (
                    <li key={item.id} className="flex justify-between gap-4 text-sm">
                      <span>{item.quantity} × {item.product_name ?? 'Menu item'}</span>
                      <span className="text-white/60">TND {(Number(item.unit_price) * item.quantity).toFixed(2)}</span>
                    </li>
                  ))}
                </ul>
                <div className="mb-5 flex justify-between border-t border-white/10 pt-4 font-semibold">
                  <span>Total</span><span className="text-[#20A477]">TND {Number(order.total_amount).toFixed(2)}</span>
                </div>
                <div className="flex gap-3">
                  {nextAction && (
                    <button disabled={saving === order.id} onClick={() => void updateOrderStatus(order.id, nextAction.status)} className="flex-1 rounded-xl bg-[#20A477] py-3 font-bold text-white hover:bg-[#1a8a63] disabled:opacity-50">
                      {saving === order.id ? 'Saving…' : nextAction.label}
                    </button>
                  )}
                  {order.status === 'pending' && (
                    <button disabled={saving === order.id} onClick={() => void updateOrderStatus(order.id, 'cancelled')} className="rounded-xl bg-red-500/20 px-5 py-3 font-bold text-red-300 hover:bg-red-500/30 disabled:opacity-50">Reject</button>
                  )}
                </div>
              </article>
            )
          })}
        </div>
      )}
    </div>
  )
}
