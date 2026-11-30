'use client'

import { useEffect, useState } from 'react'
import { useRouter, usePathname } from 'next/navigation'
import Link from 'next/link'
import Image from 'next/image'
import { supabase } from '@/lib/supabase'

export default function DashboardLayout({ children }: { children: React.ReactNode }) {
  const router = useRouter()
  const pathname = usePathname()
  const [authorized, setAuthorized] = useState(false)
  const [checking, setChecking] = useState(true)

  useEffect(() => {
    let active = true
    const verifyRestaurant = async () => {
      const { data: { user }, error: userError } = await supabase.auth.getUser()
      if (!active) return
      if (userError || !user) {
        router.replace('/login')
        return
      }

      const { data: profile, error: profileError } = await supabase
        .from('profiles')
        .select('role')
        .eq('id', user.id)
        .single()
      if (!active) return
      if (profileError || profile?.role !== 'restaurant') {
        await supabase.auth.signOut()
        router.replace('/login')
        return
      }
      setAuthorized(true)
      setChecking(false)
    }

    void verifyRestaurant()
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!session) router.replace('/login')
    })
    return () => {
      active = false
      subscription.unsubscribe()
    }
  }, [router])

  const handleLogout = async () => {
    const { error } = await supabase.auth.signOut()
    if (error) {
      window.alert(`Could not sign out: ${error.message}`)
      return
    }
    router.replace('/login')
  }

  const navItems = [
    { name: 'Live Orders', path: '/dashboard' },
    { name: 'Menu Management', path: '/dashboard/menu' },
    { name: 'Restaurant Settings', path: '/dashboard/settings' },
  ]

  if (checking || !authorized) {
    return (
      <main className="flex min-h-screen items-center justify-center bg-[#0A0F0D] text-white">
        <p className="text-white/60">{checking ? 'Checking restaurant access…' : 'Redirecting…'}</p>
      </main>
    )
  }

  return (
    <div className="flex min-h-dvh overflow-hidden bg-[#080e0b] font-sans text-white">
      <aside className="z-20 hidden w-72 shrink-0 flex-col border-r border-white/10 bg-white/[0.035] p-6 shadow-[4px_0_24px_rgba(0,0,0,0.2)] backdrop-blur-2xl md:flex">
        <div className="mb-12 flex items-center gap-3">
          <Image src="/quickly-chat-mark.svg" width={44} height={44} alt="" priority />
          <div>
            <h2 className="text-xl font-bold tracking-tight text-white">Quickly Chat</h2>
            <p className="mt-1 text-[10px] font-bold tracking-[0.2em] text-[#35D39A]">RESTAURANT</p>
          </div>
        </div>
        
        <nav className="space-y-2 flex-1">
          {navItems.map((item) => {
            const isActive = pathname === item.path
            return (
              <Link key={item.name} href={item.path} className={'block w-full text-left px-4 py-3 rounded-xl transition-all duration-300 font-medium text-sm ' + (isActive ? 'bg-white/10 text-white shadow-[inset_0_1px_1px_rgba(255,255,255,0.1)]' : 'text-white/60 hover:bg-white/5 hover:text-white')}>
                {item.name}
              </Link>
            )
          })}
        </nav>

        <div className="mt-auto pt-6 border-t border-white/10">
          <button onClick={handleLogout} className="w-full py-3 bg-red-500/10 text-red-400 rounded-xl hover:bg-red-500/20 hover:text-red-300 transition-all font-semibold text-sm border border-red-500/20">
            Log Out
          </button>
        </div>
      </aside>

      <main className="relative flex min-w-0 flex-1 flex-col overflow-hidden">
        <div className="absolute top-[-10%] right-[-5%] w-[600px] h-[600px] bg-[#20A477] rounded-full mix-blend-screen filter blur-[150px] opacity-20 pointer-events-none"></div>
        <div className="absolute bottom-[-10%] left-[20%] w-[500px] h-[500px] bg-[#123C32] rounded-full mix-blend-screen filter blur-[120px] opacity-40 pointer-events-none"></div>

        <header className="sticky top-0 z-30 border-b border-white/10 bg-[#080e0b]/85 px-4 py-4 backdrop-blur-2xl md:px-10 md:py-5">
          <div className="flex items-center justify-between gap-4">
            <div className="flex items-center gap-3">
              <Image className="md:hidden" src="/quickly-chat-mark.svg" width={38} height={38} alt="" priority />
              <div>
                <h1 className="text-xl font-semibold tracking-tight text-white md:text-3xl">
                  {navItems.find((item) => item.path === pathname)?.name ?? 'Restaurant'}
                </h1>
                <p className="mt-1 hidden text-xs text-white/45 sm:block">Restaurant operations · Quickly Chat</p>
              </div>
            </div>
            <button onClick={handleLogout} className="rounded-xl border border-red-400/20 bg-red-400/10 px-3 py-2 text-xs font-semibold text-red-200 transition-colors hover:bg-red-400/20 md:hidden">
              Log out
            </button>
          </div>
          <nav className="mt-4 flex gap-2 overflow-x-auto pb-1 md:hidden" aria-label="Restaurant navigation">
            {navItems.map((item) => {
              const isActive = pathname === item.path
              return (
                <Link
                  key={item.name}
                  href={item.path}
                  aria-current={isActive ? 'page' : undefined}
                  className={`shrink-0 rounded-full border px-3 py-2 text-xs font-medium transition-colors ${
                    isActive
                      ? 'border-[#35D39A]/35 bg-[#35D39A]/15 text-[#9AF0CB]'
                      : 'border-white/10 bg-white/5 text-white/65'
                  }`}
                >
                  {item.name}
                </Link>
              )
            })}
          </nav>
        </header>

        <div className="flex-1 overflow-y-auto relative z-10">
          {children}
        </div>
      </main>
    </div>
  )
}
