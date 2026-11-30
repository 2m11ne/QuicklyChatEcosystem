'use client'

import { FormEvent, useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

type SettingsForm = {
  id: string
  status: string
  name: string
  description: string
  address: string
  openingTime: string
  closingTime: string
}

const fieldClass = 'w-full rounded-xl border border-white/10 bg-black/40 px-4 py-3 text-white outline-none focus:border-[#20A477]'

export default function RestaurantSettingsPage() {
  const [settings, setSettings] = useState<SettingsForm | null>(null)
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')

  const loadSettings = useCallback(async (manual = false) => {
    if (manual) setRefreshing(true)
    const { data: { user }, error: userError } = await supabase.auth.getUser()
    if (userError || !user) {
      setError(userError?.message ?? 'Please sign in again.')
      setLoading(false)
      setRefreshing(false)
      return
    }
    const { data, error } = await supabase
      .from('restaurants')
      .select('id,status,name,description,address,opening_time,closing_time')
      .eq('owner_id', user.id)
      .limit(1)
      .maybeSingle()
    if (error) setError(error.message)
    else if (data) {
      setSettings({
        id: data.id,
        status: data.status,
        name: data.name,
        description: data.description ?? '',
        address: data.address,
        openingTime: data.opening_time?.slice(0, 5) ?? '',
        closingTime: data.closing_time?.slice(0, 5) ?? '',
      })
      setError('')
    }
    setLoading(false)
    setRefreshing(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(() => loadSettings())
    const channel = supabase
      .channel('restaurant-settings')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'restaurants' }, () => void loadSettings())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [loadSettings])

  const saveSettings = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (!settings) return
    setSaving(true)
    setError('')
    setMessage('')
    const { error } = await supabase
      .from('restaurants')
      .update({
        name: settings.name.trim(),
        description: settings.description.trim(),
        address: settings.address.trim(),
        opening_time: settings.openingTime || null,
        closing_time: settings.closingTime || null,
      })
      .eq('id', settings.id)
    if (error) setError(error.message)
    else setMessage('Restaurant profile saved.')
    setSaving(false)
  }

  if (loading) return <div className="p-10 text-center text-white/60">Loading restaurant settings…</div>
  if (!settings) {
    return <div className="m-6 rounded-3xl border border-white/10 bg-white/5 p-8 text-white/70 md:m-10">Submit your restaurant application before editing these settings.</div>
  }

  return (
    <div className="space-y-5 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Restaurant profile</h2>
          <p className="mt-1 text-sm text-white/55">Keep your public details and opening hours current.</p>
        </div>
        <button type="button" disabled={refreshing} onClick={() => void loadSettings(true)} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
          {refreshing ? 'Refreshing…' : 'Refresh'}
        </button>
      </div>
      <form onSubmit={saveSettings} className="max-w-2xl space-y-5 rounded-3xl border border-white/10 bg-white/5 p-7 backdrop-blur-xl md:p-9">
        <div>
          <h2 className="text-xl font-semibold">Restaurant profile</h2>
          <p className="mt-1 text-sm text-white/50">Approval status: {settings.status}</p>
        </div>
        {error && <p role="alert" className="rounded-xl bg-red-500/10 p-3 text-sm text-red-200">{error}</p>}
        {message && <p role="status" className="rounded-xl bg-[#20A477]/10 p-3 text-sm text-[#8de0bc]">{message}</p>}
        <label className="block text-sm text-white/70">Restaurant name
          <input required maxLength={100} value={settings.name} onChange={(event) => setSettings({ ...settings, name: event.target.value })} className={`${fieldClass} mt-2`} />
        </label>
        <label className="block text-sm text-white/70">Description
          <textarea maxLength={1000} rows={4} value={settings.description} onChange={(event) => setSettings({ ...settings, description: event.target.value })} className={`${fieldClass} mt-2`} />
        </label>
        <label className="block text-sm text-white/70">Address
          <input required maxLength={250} value={settings.address} onChange={(event) => setSettings({ ...settings, address: event.target.value })} className={`${fieldClass} mt-2`} />
        </label>
        <div className="grid gap-4 sm:grid-cols-2">
          <label className="block text-sm text-white/70">Opening time
            <input type="time" value={settings.openingTime} onChange={(event) => setSettings({ ...settings, openingTime: event.target.value })} className={`${fieldClass} mt-2`} />
          </label>
          <label className="block text-sm text-white/70">Closing time
            <input type="time" value={settings.closingTime} onChange={(event) => setSettings({ ...settings, closingTime: event.target.value })} className={`${fieldClass} mt-2`} />
          </label>
        </div>
        <button disabled={saving} className="rounded-xl bg-[#20A477] px-6 py-3 font-semibold text-white hover:bg-[#1a8a63] disabled:opacity-50">
          {saving ? 'Saving…' : 'Save profile'}
        </button>
      </form>
    </div>
  )
}
