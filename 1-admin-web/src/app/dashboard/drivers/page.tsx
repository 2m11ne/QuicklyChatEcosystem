'use client'

import { useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

type Driver = {
  id: string
  full_name: string | null
  email: string | null
  phone: string | null
  is_online: boolean
  created_at: string
}

export default function DriversPage() {
  const [drivers, setDrivers] = useState<Driver[]>([])
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState('')

  const loadDrivers = useCallback(async (manual = false) => {
    if (manual) setRefreshing(true)
    const { data, error } = await supabase.from('profiles').select('id,full_name,email,phone,is_online,created_at').eq('role', 'driver').order('created_at', { ascending: false }).limit(200)
    if (error) setError(error.message)
    else {
      setDrivers((data ?? []) as Driver[])
      setError('')
    }
    setLoading(false)
    setRefreshing(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(() => loadDrivers())
    const channel = supabase
      .channel('admin-drivers')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'profiles' }, () => void loadDrivers())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [loadDrivers])

  return (
    <div className="space-y-5 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Driver fleet</h2>
          <p className="mt-1 text-sm text-white/55">Monitor driver accounts and online availability.</p>
        </div>
        <button type="button" disabled={refreshing} onClick={() => void loadDrivers(true)} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
          {refreshing ? 'Refreshing…' : 'Refresh'}
        </button>
      </div>
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">Could not load drivers: {error}</p>}
      <div className="overflow-x-auto rounded-3xl border border-white/10 bg-white/5 shadow-xl backdrop-blur-xl">
        <table className="w-full min-w-[650px] text-left">
          <thead>
            <tr className="border-b border-white/10 text-[#DDF2E8]/60 text-sm">
              <th className="p-6 font-medium">Name</th>
              <th className="p-6 font-medium">Email</th>
              <th className="p-6 font-medium">Phone</th>
              <th className="p-6 font-medium">Status</th>
              <th className="p-6 font-medium">Actions</th>
            </tr>
          </thead>
          <tbody>
            {loading ? (
              <tr><td colSpan={5} className="p-6 text-center text-white/50">Loading drivers…</td></tr>
            ) : drivers.length === 0 ? (
              <tr><td colSpan={5} className="p-6 text-center text-white/50">No drivers found.</td></tr>
            ) : drivers.map((driver) => (
              <tr key={driver.id} className="border-b border-white/5">
                <td className="p-6 text-white">{driver.full_name || 'Driver'}</td>
                <td className="p-6 text-white/70">{driver.email || '—'}</td>
                <td className="p-6 text-white/70">{driver.phone || '—'}</td>
                <td className="p-6"><span className={`rounded-full px-3 py-1 text-xs font-semibold ${driver.is_online ? 'bg-[#20A477]/20 text-[#20A477]' : 'bg-white/10 text-white/50'}`}>{driver.is_online ? 'ONLINE' : 'OFFLINE'}</span></td>
                <td className="p-6 text-white/60">{new Date(driver.created_at).toLocaleDateString()}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  )
}
