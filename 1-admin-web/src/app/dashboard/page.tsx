'use client'

import { useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

type LiveDriver = {
  driver_id: string
  full_name: string | null
  phone: string | null
  latitude: number
  longitude: number
  updated_at: string
}

type OverviewStats = {
  orders: number
  restaurants: number
  drivers: number
  onlineDrivers: number
  pendingRestaurants: number
}

export default function Dashboard() {
  const [stats, setStats] = useState<OverviewStats>({
    orders: 0,
    restaurants: 0,
    drivers: 0,
    onlineDrivers: 0,
    pendingRestaurants: 0,
  })
  const [drivers, setDrivers] = useState<LiveDriver[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  const fetchOverview = useCallback(async () => {
    const [orders, restaurants, driversCount, pending, locations] = await Promise.all([
      supabase.from('orders').select('*', { count: 'exact', head: true }),
      supabase.from('restaurants').select('*', { count: 'exact', head: true }),
      supabase.from('profiles').select('*', { count: 'exact', head: true }).eq('role', 'driver'),
      supabase.from('restaurants').select('*', { count: 'exact', head: true }).eq('status', 'pending'),
      supabase.rpc('get_live_driver_locations'),
    ])
    const firstError = orders.error ?? restaurants.error ?? driversCount.error ?? pending.error ?? locations.error
    if (firstError) {
      setError(firstError.message)
      setLoading(false)
      return
    }
    setStats({
      orders: orders.count ?? 0,
      restaurants: restaurants.count ?? 0,
      drivers: driversCount.count ?? 0,
      onlineDrivers: (locations.data ?? []).length,
      pendingRestaurants: pending.count ?? 0,
    })
    setDrivers((locations.data ?? []) as LiveDriver[])
    setError('')
    setLoading(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(fetchOverview)
    const channel = supabase
      .channel('admin-overview')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'orders' }, () => void fetchOverview())
      .on('postgres_changes', { event: '*', schema: 'public', table: 'restaurants' }, () => void fetchOverview())
      .on('postgres_changes', { event: '*', schema: 'public', table: 'driver_locations' }, () => void fetchOverview())
      .subscribe()

    return () => {
      void supabase.removeChannel(channel)
    }
  }, [fetchOverview])

  const latestDriver = drivers[0]
  const mapUrl = latestDriver
    ? `https://www.openstreetmap.org/export/embed.html?bbox=${latestDriver.longitude - 0.02}%2C${latestDriver.latitude - 0.015}%2C${latestDriver.longitude + 0.02}%2C${latestDriver.latitude + 0.015}&layer=mapnik&marker=${latestDriver.latitude}%2C${latestDriver.longitude}`
    : null

  return (
    <div className="space-y-8 p-6 md:p-10">
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">Could not load dashboard: {error}</p>}

      <section className="grid grid-cols-1 gap-5 sm:grid-cols-2 xl:grid-cols-5" aria-label="Platform statistics">
        {[
          ['Total orders', stats.orders],
          ['Restaurants', stats.restaurants],
          ['Pending approvals', stats.pendingRestaurants],
          ['Registered drivers', stats.drivers],
          ['Drivers sharing location', stats.onlineDrivers],
        ].map(([label, value]) => (
          <article key={label} className="rounded-3xl border border-white/10 bg-white/5 p-7 shadow-xl backdrop-blur-xl">
            <p className="mb-3 text-sm text-[#DDF2E8]/60">{label}</p>
            <p className="text-4xl font-bold">{loading ? '…' : value}</p>
          </article>
        ))}
      </section>

      <section className="grid gap-6 xl:grid-cols-[minmax(0,2fr)_minmax(280px,1fr)]">
        <article className="min-h-[420px] rounded-3xl border border-white/10 bg-white/5 p-6 backdrop-blur-xl">
          <div className="mb-5 flex items-center justify-between gap-4">
            <div>
              <h2 className="text-lg font-semibold">Live driver map</h2>
              <p className="mt-1 text-sm text-white/50">Latest driver GPS update</p>
            </div>
            <button onClick={() => void fetchOverview()} className="rounded-lg border border-white/10 px-3 py-2 text-sm text-white/70 hover:bg-white/10">Refresh</button>
          </div>
          {mapUrl ? (
            <iframe title="OpenStreetMap showing the latest driver location" src={mapUrl} className="h-[330px] w-full rounded-2xl border-0" loading="lazy" />
          ) : (
            <div className="flex h-[330px] items-center justify-center rounded-2xl border border-white/5 bg-black/30 text-center text-sm text-white/50">
              No driver locations yet. A location appears after a driver shares their position.
            </div>
          )}
        </article>

        <article className="rounded-3xl border border-white/10 bg-white/5 p-6 backdrop-blur-xl">
          <h2 className="mb-5 text-lg font-semibold">Online locations</h2>
          {drivers.length === 0 ? (
            <p className="text-sm text-white/50">No driver locations have been reported.</p>
          ) : (
            <ul className="space-y-3">
              {drivers.map((driver) => (
                <li key={driver.driver_id} className="rounded-2xl border border-white/10 bg-black/20 p-4">
                  <p className="font-medium">{driver.full_name || 'Driver'}</p>
                  {driver.phone && <p className="mt-1 text-sm text-white/50">{driver.phone}</p>}
                  <a
                    className="mt-2 inline-block text-sm text-[#20A477] hover:underline"
                    href={`https://www.openstreetmap.org/?mlat=${driver.latitude}&mlon=${driver.longitude}#map=16/${driver.latitude}/${driver.longitude}`}
                    target="_blank"
                    rel="noreferrer"
                  >
                    Open location
                  </a>
                  <p className="mt-1 text-xs text-white/40">{new Date(driver.updated_at).toLocaleString()}</p>
                </li>
              ))}
            </ul>
          )}
        </article>
      </section>
    </div>
  )
}