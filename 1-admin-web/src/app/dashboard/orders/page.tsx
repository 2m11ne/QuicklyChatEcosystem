'use client'

import { useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

type Order = {
  id: string
  status: 'pending' | 'accepted' | 'preparing' | 'ready_for_pickup' | 'picked_up' | 'delivered' | 'cancelled'
  total_amount: number
  delivery_fee: number
  created_at: string
  delivery_address: string
  restaurant: { name: string } | null
  customer: { full_name: string | null } | null
}

export default function OrdersPage() {
  const [orders, setOrders] = useState<Order[]>([])
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState('')
  const [savingId, setSavingId] = useState<string | null>(null)
  const [search, setSearch] = useState('')
  const [statusFilter, setStatusFilter] = useState('all')

  const loadOrders = useCallback(async (manual = false) => {
    if (manual) setRefreshing(true)
    const { data, error } = await supabase
      .from('orders')
      .select('id,status,total_amount,delivery_fee,delivery_address,created_at,restaurant:restaurants(name),customer:profiles!orders_customer_id_fkey(full_name)')
      .order('created_at', { ascending: false })
      .limit(100)
    if (error) setError(error.message)
    else {
      setOrders((data ?? []) as unknown as Order[])
      setError('')
    }
    setLoading(false)
    setRefreshing(false)
  }, [])

  const filteredOrders = orders.filter((order) => {
    const query = search.trim().toLowerCase()
    const matchesStatus = statusFilter === 'all' || order.status === statusFilter
    const matchesSearch = !query || [
      order.id,
      order.customer?.full_name ?? '',
      order.restaurant?.name ?? '',
      order.delivery_address,
    ].some((value) => value.toLowerCase().includes(query))
    return matchesStatus && matchesSearch
  })

  const updateStatus = async (orderId: string, status: Order['status']) => {
    setSavingId(orderId)
    const { error } = await supabase.from('orders').update({ status }).eq('id', orderId)
    if (error) setError(error.message)
    else await loadOrders(true)
    setSavingId(null)
  }

  useEffect(() => {
    void Promise.resolve().then(() => loadOrders())
    const channel = supabase
      .channel('admin-orders')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'orders' }, () => void loadOrders())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [loadOrders])

  return (
    <div className="space-y-5 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Order operations</h2>
          <p className="mt-1 text-sm text-white/55">Track platform orders and correct a status when support requires it.</p>
        </div>
        <div className="flex flex-wrap gap-3">
          <input
            type="search"
            aria-label="Search orders"
            placeholder="Search ID, customer, restaurant, address"
            value={search}
            onChange={(event) => setSearch(event.target.value)}
            className="min-w-60 rounded-xl border border-white/10 bg-black/40 px-4 py-2.5 text-sm text-white outline-none focus:border-[#20A477]"
          />
          <select
            aria-label="Filter orders by status"
            value={statusFilter}
            onChange={(event) => setStatusFilter(event.target.value)}
            className="rounded-xl border border-white/10 bg-[#111916] px-4 py-2.5 text-sm text-white"
          >
            <option value="all">All statuses</option>
            {['pending', 'accepted', 'preparing', 'ready_for_pickup', 'picked_up', 'delivered', 'cancelled'].map((status) => (
              <option key={status} value={status}>{status.replaceAll('_', ' ')}</option>
            ))}
          </select>
          <button type="button" disabled={refreshing} onClick={() => void loadOrders(true)} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
            {refreshing ? 'Refreshing…' : 'Refresh'}
          </button>
        </div>
      </div>
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">Could not load orders: {error}</p>}
      <div className="overflow-x-auto rounded-3xl border border-white/10 bg-white/5 shadow-xl backdrop-blur-xl">
        <table className="w-full min-w-[760px] text-left">
          <thead>
            <tr className="border-b border-white/10 text-[#DDF2E8]/60 text-sm">
              <th className="p-6 font-medium">Order ID</th>
              <th className="p-6 font-medium">Customer</th>
              <th className="p-6 font-medium">Restaurant</th>
              <th className="p-6 font-medium">Total</th>
              <th className="p-6 font-medium">Status</th>
              <th className="p-6 font-medium">Delivery</th>
              <th className="p-6 font-medium">Update status</th>
            </tr>
          </thead>
          <tbody>
            {loading ? (
              <tr><td colSpan={7} className="p-6 text-center text-white/50">Loading orders…</td></tr>
            ) : filteredOrders.length === 0 ? (
              <tr><td colSpan={7} className="p-6 text-center text-white/50">{orders.length === 0 ? 'No orders found.' : 'No orders match these filters.'}</td></tr>
            ) : filteredOrders.map((order) => (
              <tr key={order.id} className="border-b border-white/5">
                <td className="p-6 font-mono text-sm text-white/70">#{order.id.slice(0, 8)}</td>
                <td className="p-6 text-white">{order.customer?.full_name || 'Customer'}</td>
                <td className="p-6 text-white/70">{order.restaurant?.name || 'Restaurant'}</td>
                <td className="p-6 font-semibold text-[#20A477]">TND {Number(order.total_amount).toFixed(2)}</td>
                <td className="p-6"><span className="rounded-full bg-white/10 px-3 py-1 text-xs font-semibold">{order.status.replaceAll('_', ' ').toUpperCase()}</span></td>
                <td className="max-w-56 truncate p-6 text-sm text-white/60" title={order.delivery_address}>{order.delivery_address}</td>
                <td className="p-6">
                  <select
                    aria-label={`Set order ${order.id.slice(0, 8)} status`}
                    disabled={savingId === order.id}
                    value={order.status}
                    onChange={(event) => void updateStatus(order.id, event.target.value as Order['status'])}
                    className="rounded-lg border border-white/10 bg-[#111916] px-3 py-2 text-sm text-white disabled:opacity-50"
                  >
                    {['pending', 'accepted', 'preparing', 'ready_for_pickup', 'picked_up', 'delivered', 'cancelled'].map((status) => <option key={status} value={status}>{status.replaceAll('_', ' ')}</option>)}
                  </select>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  )
}
