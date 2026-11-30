'use client'

import { useCallback, useEffect, useState } from 'react'
import { supabase } from '@/lib/supabase'

export default function SettingsPage() {
  const [commission, setCommission] = useState('15')
  const [deliveryFee, setDeliveryFee] = useState('2')
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [saving, setSaving] = useState(false)
  const [message, setMessage] = useState('')
  const [error, setError] = useState('')

  const loadSettings = useCallback(async (manual = false) => {
    if (manual) setRefreshing(true)
    const { data, error } = await supabase.from('platform_settings').select('commission_percent,delivery_fee').eq('id', true).single()
    if (error) setError(error.message)
    else if (data) {
      setCommission(String(data.commission_percent))
      setDeliveryFee(String(data.delivery_fee))
      setError('')
    }
    setLoading(false)
    setRefreshing(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(() => loadSettings())
    const channel = supabase
      .channel('admin-settings')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'platform_settings' }, () => void loadSettings())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [loadSettings])

  const saveSettings = async (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    const commissionValue = Number(commission)
    const deliveryFeeValue = Number(deliveryFee)
    if (!Number.isFinite(commissionValue) || commissionValue < 0 || commissionValue > 100) {
      setError('Commission must be between 0 and 100.')
      return
    }
    if (!Number.isFinite(deliveryFeeValue) || deliveryFeeValue < 0) {
      setError('Delivery fee must be zero or more.')
      return
    }
    setSaving(true)
    setError('')
    setMessage('')
    const { error } = await supabase.from('platform_settings').upsert({
      id: true,
      commission_percent: commissionValue,
      delivery_fee: deliveryFeeValue,
      updated_at: new Date().toISOString(),
    })
    if (error) setError(error.message)
    else setMessage('Settings saved.')
    setSaving(false)
  }

  return (
    <div className="space-y-5 p-4 md:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h2 className="text-xl font-semibold text-white md:text-2xl">Platform settings</h2>
          <p className="mt-1 text-sm text-white/55">Configure the default delivery fee and marketplace commission.</p>
        </div>
        <button type="button" disabled={refreshing} onClick={() => void loadSettings(true)} className="rounded-xl border border-white/10 bg-white/5 px-4 py-2.5 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
          {refreshing ? 'Refreshing…' : 'Refresh'}
        </button>
      </div>
      <div className="max-w-xl rounded-3xl border border-white/10 bg-white/5 p-8 shadow-xl backdrop-blur-xl">
        <h2 className="mb-6 text-xl font-semibold text-white">Platform Settings</h2>
        <form onSubmit={saveSettings} className="space-y-5">
          <div>
            <label className="block text-sm font-medium text-[#DDF2E8]/60 mb-2">Platform Commission (%)</label>
            <input required min="0" max="100" step="0.01" type="number" value={commission} onChange={(event) => setCommission(event.target.value)} className="w-full rounded-xl border border-white/10 bg-black/40 px-4 py-3 text-white focus:border-[#20A477] focus:outline-none" />
          </div>
          <div>
            <label className="mb-2 block text-sm font-medium text-[#DDF2E8]/60">Delivery Fee (TND)</label>
            <input required min="0" step="0.01" type="number" value={deliveryFee} onChange={(event) => setDeliveryFee(event.target.value)} className="w-full rounded-xl border border-white/10 bg-black/40 px-4 py-3 text-white focus:border-[#20A477] focus:outline-none" />
          </div>
          {error && <p role="alert" className="text-sm text-red-300">{error}</p>}
          {message && <p role="status" className="text-sm text-[#20A477]">{message}</p>}
          <button disabled={loading || saving} className="rounded-xl bg-[#20A477] px-6 py-3 font-semibold text-white transition-colors hover:bg-[#1a8a63] disabled:opacity-50">
            {loading ? 'Loading…' : saving ? 'Saving…' : 'Save Settings'}
          </button>
        </form>
      </div>
    </div>
  )
}
