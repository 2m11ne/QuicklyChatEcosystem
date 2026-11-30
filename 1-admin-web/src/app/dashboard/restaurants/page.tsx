'use client'

import { useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

type Restaurant = {
  id: string
  name: string
  address: string
  status: 'pending' | 'approved' | 'rejected' | 'suspended'
  created_at: string
}

export default function RestaurantsPage() {
  const [restaurants, setRestaurants] = useState<Restaurant[]>([])
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [savingId, setSavingId] = useState<string | null>(null)
  const [error, setError] = useState('')

  const fetchRestaurants = useCallback(async (manual = false) => {
    if (manual) setRefreshing(true)
    const { data, error } = await supabase.from('restaurants').select('*').order('created_at', { ascending: false })
    if (error) {
      setError(error.message)
    } else {
      setRestaurants((data ?? []) as Restaurant[])
      setError('')
    }
    setLoading(false)
    setRefreshing(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(() => fetchRestaurants())
    const channel = supabase
      .channel('admin-restaurants')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'restaurants' }, () => void fetchRestaurants())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [fetchRestaurants])

  const updateStatus = async (id: string, newStatus: Restaurant['status']) => {
    setSavingId(id)
    const { error } = await supabase.from('restaurants').update({ status: newStatus }).eq('id', id)
    if (error) {
      setError(error.message)
    } else {
      await fetchRestaurants(true)
    }
    setSavingId(null)
  }

  return (
    <div className="space-y-5 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Restaurant approvals</h2>
          <p className="mt-1 text-sm text-white/55">Review applications and manage restaurant access.</p>
        </div>
        <button type="button" disabled={refreshing} onClick={() => void fetchRestaurants(true)} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
          {refreshing ? 'Refreshing…' : 'Refresh'}
        </button>
      </div>
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">Could not complete the request: {error}</p>}
      <div className="overflow-x-auto rounded-3xl border border-white/10 bg-white/5 shadow-xl backdrop-blur-xl">
        <table className="w-full min-w-[700px] text-left">
          <thead>
            <tr className="border-b border-white/10 text-[#DDF2E8]/60 text-sm">
              <th className="p-6 font-medium">Name</th>
              <th className="p-6 font-medium">Address</th>
              <th className="p-6 font-medium">Status</th>
              <th className="p-6 font-medium">Actions</th>
            </tr>
          </thead>
          <tbody>
            {loading ? (
              <tr><td colSpan={4} className="p-6 text-center text-white/50">Loading...</td></tr>
            ) : restaurants.length === 0 ? (
              <tr><td colSpan={4} className="p-6 text-center text-white/50">No restaurants found.</td></tr>
            ) : (
              restaurants.map((r) => (
                <tr key={r.id} className="border-b border-white/5 hover:bg-white/5 transition-colors">
                  <td className="p-6 text-white font-medium">{r.name}</td>
                  <td className="p-6 text-[#DDF2E8]/70">{r.address}</td>
                  <td className="p-6">
                    <span className={`rounded-full px-3 py-1 text-xs font-bold ${r.status === 'approved' ? 'bg-[#20A477]/20 text-[#20A477]' : r.status === 'rejected' || r.status === 'suspended' ? 'bg-red-500/20 text-red-300' : 'bg-amber-500/20 text-amber-200'}`}>
                      {r.status.toUpperCase()}
                    </span>
                  </td>
                  <td className="p-6 space-x-3">
                    {r.status !== 'approved' && <button disabled={savingId === r.id} onClick={() => void updateStatus(r.id, 'approved')} className="text-sm font-semibold text-[#20A477] transition-colors hover:text-[#1a8a63] disabled:opacity-50">{savingId === r.id ? 'Saving…' : 'Approve'}</button>}
                    {r.status !== 'rejected' && <button disabled={savingId === r.id} onClick={() => void updateStatus(r.id, 'rejected')} className="text-sm font-semibold text-red-400 transition-colors hover:text-red-300 disabled:opacity-50">{savingId === r.id ? 'Saving…' : 'Reject'}</button>}
                  </td>
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>
    </div>
  )
}
