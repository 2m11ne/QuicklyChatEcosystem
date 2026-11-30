'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import Image from 'next/image'
import { usePathname, useRouter } from 'next/navigation'
import { supabase } from '@/lib/supabase'

const navigation = [
  { label: 'Overview', href: '/dashboard' },
  { label: 'Orders', href: '/dashboard/orders' },
  { label: 'Support', href: '/dashboard/support' },
  { label: 'Restaurants', href: '/dashboard/restaurants' },
  { label: 'Drivers', href: '/dashboard/drivers' },
  { label: 'Customers', href: '/dashboard/customers' },
  { label: 'Settings', href: '/dashboard/settings' },
]

export default function DashboardLayout({ children }: { children: React.ReactNode }) {
  const router = useRouter()
  const pathname = usePathname()
  const [authorized, setAuthorized] = useState(false)
  const [checking, setChecking] = useState(true)

  useEffect(() => {
    let active = true

    const verifyAdmin = async () => {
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
      if (profileError || profile?.role !== 'admin') {
        await supabase.auth.signOut()
        router.replace('/login')
        return
      }

      setAuthorized(true)
      setChecking(false)
    }

    void verifyAdmin()
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!session) {
        router.replace('/login')
      }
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

  if (checking || !authorized) {
    return (
      <main className="flex min-h-screen items-center justify-center bg-[#0A0F0D] text-white">
        <p className="text-white/60">{checking ? 'Checking administrator access…' : 'Redirecting…'}</p>
      </main>
    )
  }

  const title = navigation.find((item) => item.href === pathname)?.label ?? 'Admin'

  return (
    <div className="flex min-h-screen bg-[#0A0F0D] font-sans text-white">
      <aside className="z-20 hidden w-72 shrink-0 flex-col border-r border-white/10 bg-white/[0.035] p-6 backdrop-blur-2xl md:flex">
        <div className="mb-12 flex items-center gap-3">
          <Image src="/quickly-chat-mark.svg" width={44} height={44} alt="" priority />
          <div>
            <h2 className="text-xl font-bold tracking-tight">Quickly Chat</h2>
            <p className="mt-1 text-[10px] font-bold tracking-[0.2em] text-[#35D39A]">ADMIN PANEL</p>
          </div>
        </div>
        <nav className="flex-1 space-y-2" aria-label="Admin navigation">
          {navigation.map((item) => (
            <Link
              key={item.href}
              href={item.href}
              aria-current={pathname === item.href ? 'page' : undefined}
              className={`block rounded-xl px-4 py-3 text-sm font-medium transition-colors ${
                pathname === item.href
                  ? 'bg-white/10 text-white'
                  : 'text-white/60 hover:bg-white/5 hover:text-white'
              }`}
            >
              {item.label}
            </Link>
          ))}
        </nav>
        <button
          onClick={handleLogout}
          className="mt-6 w-full rounded-xl border border-red-500/20 bg-red-500/10 py-3 text-sm font-semibold text-red-400 transition-colors hover:bg-red-500/20"
        >
          Log Out
        </button>
      </aside>

      <main className="relative flex min-w-0 flex-1 flex-col overflow-hidden">
        <div className="pointer-events-none absolute -right-20 -top-40 h-[500px] w-[500px] rounded-full bg-[#20A477] opacity-10 blur-[140px]" />
        <header className="sticky top-0 z-30 border-b border-white/10 bg-[#080e0b]/85 px-4 py-4 backdrop-blur-2xl md:px-10 md:py-5">
          <div className="flex items-center justify-between gap-4">
            <div className="flex items-center gap-3">
              <Image className="md:hidden" src="/quickly-chat-mark.svg" width={38} height={38} alt="" priority />
              <div>
                <h1 className="text-xl font-semibold tracking-tight md:text-3xl">{title}</h1>
                <p className="mt-1 hidden text-xs text-white/45 sm:block">Quickly Chat · Platform operations</p>
              </div>
            </div>
            <button
              onClick={handleLogout}
              className="rounded-xl border border-red-400/20 bg-red-400/10 px-3 py-2 text-xs font-semibold text-red-200 transition-colors hover:bg-red-400/20 md:hidden"
            >
              Log out
            </button>
          </div>
          <nav className="mt-4 flex gap-2 overflow-x-auto pb-1 md:hidden" aria-label="Admin navigation">
            {navigation.map((item) => (
              <Link
                key={item.href}
                href={item.href}
                aria-current={pathname === item.href ? 'page' : undefined}
                className={`shrink-0 rounded-full border px-3 py-2 text-xs font-medium transition-colors ${
                  pathname === item.href
                    ? 'border-[#35D39A]/35 bg-[#35D39A]/15 text-[#9AF0CB]'
                    : 'border-white/10 bg-white/5 text-white/65'
                }`}
              >
                {item.label}
              </Link>
            ))}
          </nav>
        </header>
        <div className="relative z-10 flex-1 overflow-y-auto">{children}</div>
      </main>
    </div>
  )
}
