'use client'

import { useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

type Customer = {
  id: string
  full_name: string | null
  email: string | null
  phone: string | null
  created_at: string
}

export default function CustomersPage() {
  const [customers, setCustomers] = useState<Customer[]>([])
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState('')
  const [promotingId, setPromotingId] = useState<string | null>(null)

  const loadCustomers = useCallback(async (manual = false) => {
    if (manual) setRefreshing(true)
    const { data, error } = await supabase.from('profiles').select('id,full_name,email,phone,created_at').eq('role', 'customer').order('created_at', { ascending: false }).limit(200)
    if (error) setError(error.message)
    else {
      setCustomers((data ?? []) as Customer[])
      setError('')
    }
    setLoading(false)
    setRefreshing(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(() => loadCustomers())
    const channel = supabase
      .channel('admin-customers')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'profiles' }, () => void loadCustomers())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [loadCustomers])

  const promoteToDriver = async (customer: Customer) => {
    if (!window.confirm(`Enable driver access for ${customer.full_name || 'this customer'}? They will be able to sign into the driver app.`)) return
    setPromotingId(customer.id)
    const { error } = await supabase.from('profiles').update({ role: 'driver' }).eq('id', customer.id)
    if (error) {
      setError(error.message)
      setPromotingId(null)
      return
    }
    await loadCustomers(true)
    setPromotingId(null)
  }

  return (
    <div className="space-y-5 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Customer accounts</h2>
          <p className="mt-1 text-sm text-white/55">Review registrations and grant driver access when needed.</p>
        </div>
        <button type="button" disabled={refreshing} onClick={() => void loadCustomers(true)} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
          {refreshing ? 'Refreshing…' : 'Refresh'}
        </button>
      </div>
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">Could not load customers: {error}</p>}
      <div className="overflow-x-auto rounded-3xl border border-white/10 bg-white/5 shadow-xl backdrop-blur-xl">
        <table className="w-full min-w-[720px] text-left">
          <thead>
            <tr className="border-b border-white/10 text-[#DDF2E8]/60 text-sm">
              <th className="p-6 font-medium">Name</th>
              <th className="p-6 font-medium">Email</th>
              <th className="p-6 font-medium">Joined</th>
              <th className="p-6 font-medium">Driver access</th>
            </tr>
          </thead>
          <tbody>
            {loading ? (
              <tr><td colSpan={4} className="p-6 text-center text-white/50">Loading customers…</td></tr>
            ) : customers.length === 0 ? (
              <tr><td colSpan={4} className="p-6 text-center text-white/50">No customers found.</td></tr>
            ) : customers.map((customer) => (
              <tr key={customer.id} className="border-b border-white/5">
                <td className="p-6 text-white">{customer.full_name || 'Customer'}</td>
                <td className="p-6 text-white/70">{customer.email || '—'}</td>
                <td className="p-6 text-white/60">{new Date(customer.created_at).toLocaleDateString()}</td>
                <td className="p-6"><button disabled={promotingId === customer.id} onClick={() => void promoteToDriver(customer)} className="rounded-lg border border-[#20A477]/30 px-3 py-2 text-sm font-semibold text-[#20A477] hover:bg-[#20A477]/10 disabled:opacity-50">{promotingId === customer.id ? 'Updating…' : 'Enable driver'}</button></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  )
}
