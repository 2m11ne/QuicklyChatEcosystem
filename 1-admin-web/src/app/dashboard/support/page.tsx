'use client'

import { useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

type Ticket = {
  id: string
  order_id: string
  customer_id: string
  subject: string
  message: string
  status: 'open' | 'in_progress' | 'resolved'
  admin_response: string | null
  created_at: string
  order: {
    id: string
    status: string
    total_amount: number
    restaurant: { name: string } | null
  } | null
}

const fieldClass = 'w-full rounded-xl border border-white/10 bg-black/40 px-4 py-3 text-white outline-none focus:border-[#20A477]'

export default function SupportPage() {
  const [tickets, setTickets] = useState<Ticket[]>([])
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [savingId, setSavingId] = useState<string | null>(null)
  const [statusFilter, setStatusFilter] = useState('open')
  const [responses, setResponses] = useState<Record<string, string>>({})
  const [statuses, setStatuses] = useState<Record<string, Ticket['status']>>({})
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')

  const loadTickets = useCallback(async (manual = false) => {
    if (manual) setRefreshing(true)
    let query = supabase
      .from('support_tickets')
      .select('id,order_id,customer_id,subject,message,status,admin_response,created_at,order:orders(id,status,total_amount,restaurant:restaurants(name))')
      .order('created_at', { ascending: false })
      .limit(200)
    if (statusFilter !== 'all') query = query.eq('status', statusFilter)
    const { data, error: loadError } = await query
    if (loadError) {
      setError(loadError.message)
    } else {
      const loaded = (data ?? []) as unknown as Ticket[]
      setTickets(loaded)
      setResponses((current) => Object.fromEntries(
        loaded.map((ticket) => [ticket.id, current[ticket.id] ?? ticket.admin_response ?? '']),
      ))
      setStatuses((current) => Object.fromEntries(
        loaded.map((ticket) => [ticket.id, current[ticket.id] ?? ticket.status]),
      ))
      setError('')
    }
    setLoading(false)
    setRefreshing(false)
  }, [statusFilter])

  useEffect(() => {
    void Promise.resolve().then(() => loadTickets())
    const channel = supabase
      .channel('admin-support-tickets')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'support_tickets' }, () => void loadTickets())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [loadTickets])

  const saveTicket = async (ticket: Ticket) => {
    const status = statuses[ticket.id] ?? ticket.status
    const response = responses[ticket.id]?.trim() ?? ''
    if (status === 'resolved' && response.length === 0) {
      setError('Add a response before resolving a customer issue.')
      return
    }
    setSavingId(ticket.id)
    setError('')
    setMessage('')
    const { error: updateError } = await supabase
      .from('support_tickets')
      .update({
        status,
        admin_response: response || null,
        updated_at: new Date().toISOString(),
      })
      .eq('id', ticket.id)
    if (updateError) setError(updateError.message)
    else {
      setMessage(`Issue for order #${ticket.order_id.slice(0, 8)} updated.`)
      await loadTickets()
    }
    setSavingId(null)
  }

  return (
    <div className="space-y-5 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Customer support</h2>
          <p className="mt-1 text-sm text-white/55">Review order issues and send customers a resolution.</p>
        </div>
        <div className="flex gap-3">
          <select
            aria-label="Filter support issues"
            value={statusFilter}
            onChange={(event) => setStatusFilter(event.target.value)}
            className="rounded-xl border border-white/10 bg-[#111916] px-4 py-2.5 text-sm text-white"
          >
            <option value="open">Open</option>
            <option value="in_progress">In progress</option>
            <option value="resolved">Resolved</option>
            <option value="all">All issues</option>
          </select>
          <button type="button" disabled={refreshing} onClick={() => void loadTickets(true)} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
            {refreshing ? 'Refreshing…' : 'Refresh'}
          </button>
        </div>
      </div>
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">{error}</p>}
      {message && <p role="status" className="rounded-xl border border-[#20A477]/20 bg-[#20A477]/10 p-4 text-[#9AF0CB]">{message}</p>}
      {loading ? (
        <p className="rounded-3xl border border-white/10 bg-white/5 p-8 text-center text-white/55">Loading customer issues…</p>
      ) : tickets.length === 0 ? (
        <p className="rounded-3xl border border-white/10 bg-white/5 p-8 text-center text-white/55">No issues match this filter.</p>
      ) : (
        <div className="grid gap-5 xl:grid-cols-2">
          {tickets.map((ticket) => (
            <article key={ticket.id} className="space-y-4 rounded-3xl border border-white/10 bg-white/5 p-6 shadow-xl backdrop-blur-xl">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div>
                  <h3 className="font-semibold text-white">{ticket.subject}</h3>
                  <p className="mt-1 text-xs text-white/45">Order #{ticket.order_id.slice(0, 8)} · {new Date(ticket.created_at).toLocaleString()}</p>
                  <p className="mt-1 text-sm text-white/60">{ticket.order?.restaurant?.name ?? 'Restaurant'} · {ticket.order?.status.replaceAll('_', ' ') ?? 'Order details unavailable'}</p>
                </div>
                <span className="rounded-full bg-white/10 px-3 py-1 text-xs font-semibold text-white/70">{ticket.status.replaceAll('_', ' ').toUpperCase()}</span>
              </div>
              <p className="whitespace-pre-wrap rounded-xl border border-white/10 bg-black/20 p-4 text-sm text-white/75">{ticket.message}</p>
              <label className="block text-sm text-white/65">
                Support response
                <textarea
                  maxLength={2000}
                  rows={3}
                  value={responses[ticket.id] ?? ''}
                  onChange={(event) => setResponses((current) => ({ ...current, [ticket.id]: event.target.value }))}
                  className={`${fieldClass} mt-2`}
                  placeholder="Write the resolution the customer will see"
                />
              </label>
              <div className="flex flex-wrap items-center justify-between gap-3">
                <select
                  aria-label={`Set issue status for order ${ticket.order_id.slice(0, 8)}`}
                  value={statuses[ticket.id] ?? ticket.status}
                  onChange={(event) => setStatuses((current) => ({ ...current, [ticket.id]: event.target.value as Ticket['status'] }))}
                  className="rounded-lg border border-white/10 bg-[#111916] px-3 py-2 text-sm text-white"
                >
                  <option value="open">Open</option>
                  <option value="in_progress">In progress</option>
                  <option value="resolved">Resolved</option>
                </select>
                <button
                  type="button"
                  disabled={savingId === ticket.id}
                  onClick={() => void saveTicket(ticket)}
                  className="rounded-xl bg-[#20A477] px-5 py-3 text-sm font-semibold text-white hover:bg-[#1a8a63] disabled:opacity-50"
                >
                  {savingId === ticket.id ? 'Saving…' : 'Save update'}
                </button>
              </div>
            </article>
          ))}
        </div>
      )}
    </div>
  )
}
