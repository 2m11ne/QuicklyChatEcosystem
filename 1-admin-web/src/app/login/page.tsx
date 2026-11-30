'use client'

import { useState } from 'react'
import { useRouter } from 'next/navigation'
import { supabase } from '@/lib/supabase'

export default function Login() {
  const router = useRouter()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')

  const handleLogin = async (e: React.FormEvent) => {
    e.preventDefault()
    setLoading(true)
    setError('')

    try {
      const { data: authData, error: authError } = await supabase.auth.signInWithPassword({
        email: email.trim(),
        password,
      })

      if (authError) throw authError

      const { data: profile, error: profileError } = await supabase
        .from('profiles')
        .select('role')
        .eq('id', authData.user.id)
        .single()

      if (profileError) throw profileError
      if (profile.role !== 'admin') {
        await supabase.auth.signOut()
        throw new Error('Access denied. You are not an administrator.')
      }

      router.replace('/dashboard')
    } catch (loginError) {
      setError(loginError instanceof Error ? loginError.message : 'Sign in failed.')
      setLoading(false)
    }
  }

  return (
    <main className="min-h-screen bg-[#0A0F0D] p-8 flex items-center justify-center relative overflow-hidden font-sans">
      {/* Deep, rich background gradients for the glass to blur over */}
      <div className="absolute top-[-20%] left-[-10%] w-[800px] h-[800px] bg-[#20A477] rounded-full mix-blend-screen filter blur-[150px] opacity-30"></div>
      <div className="absolute bottom-[-20%] right-[-10%] w-[800px] h-[800px] bg-[#123C32] rounded-full mix-blend-screen filter blur-[150px] opacity-50"></div>
      <div className="absolute top-[20%] right-[20%] w-[400px] h-[400px] bg-[#DDF2E8] rounded-full mix-blend-overlay filter blur-[100px] opacity-10"></div>

      {/* The refined Glass Card */}
      <div className="relative z-10 w-full max-w-[420px] p-10 rounded-[32px] bg-white/5 backdrop-blur-[30px] border border-white/10 shadow-[0_16px_40px_-5px_rgba(0,0,0,0.5),inset_0_1px_1px_rgba(255,255,255,0.2)]">
        
        <div className="text-center mb-10">
          <h1 className="text-[32px] font-semibold text-white tracking-tight mb-2">Admin Portal</h1>
          <p className="text-[#DDF2E8]/60 text-sm font-medium">Sign in to manage Quickly Chat</p>
        </div>

        <form onSubmit={handleLogin} className="space-y-5">
          <div>
            <label className="block text-xs font-semibold text-white/70 uppercase tracking-wider mb-2 ml-1">Email Address</label>
            <input 
              type="email" 
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              className="w-full px-5 py-4 rounded-2xl bg-black/20 border border-white/10 text-white placeholder-white/30 focus:outline-none focus:ring-2 focus:ring-[#20A477]/50 focus:border-[#20A477]/50 transition-all duration-300"
              placeholder="admin@quicklychat.com"
              required
            />
          </div>

          <div>
            <label className="block text-xs font-semibold text-white/70 uppercase tracking-wider mb-2 ml-1">Password</label>
            <input 
              type="password" 
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              className="w-full px-5 py-4 rounded-2xl bg-black/20 border border-white/10 text-white placeholder-white/30 focus:outline-none focus:ring-2 focus:ring-[#20A477]/50 focus:border-[#20A477]/50 transition-all duration-300"
              placeholder="••••••••"
              required
            />
          </div>

          {error && <p className="text-[#ff6b6b] text-sm font-medium text-center bg-red-500/10 py-2 rounded-lg">{error}</p>}

          <button 
            type="submit" 
            disabled={loading}
            className="w-full mt-4 py-4 bg-[#20A477] hover:bg-[#1a8a63] text-white text-[15px] font-semibold rounded-2xl transition-all duration-300 shadow-[0_4px_20px_rgba(32,164,119,0.4)] disabled:opacity-50 hover:-translate-y-0.5"
          >
            {loading ? 'Authenticating...' : 'Sign In'}
          </button>
        </form>
      </div>
    </main>
  )
}