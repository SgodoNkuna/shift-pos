import { createClient, type SupabaseClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined
const key = import.meta.env.VITE_SUPABASE_KEY as string | undefined

/** Null when the app was built without a server (phone-only mode). */
export const supabase: SupabaseClient | null = url && key
  ? createClient(url, key, { auth: { persistSession: true, autoRefreshToken: true, storageKey: 'shiftpos-auth' } })
  : null
export const SUPABASE_URL = url ?? ''
export const SUPABASE_KEY = key ?? ''

/** The staff id this phone is signed in as, or null. */
export async function deviceStaffId(): Promise<string | null> {
  if (!supabase) return null
  // Read the saved sign-in straight from the phone first: no network, no waiting. On a weak signal getSession() can
  // stall while it refreshes the sign-in, which used to leave a blank screen on start.
  try {
    const raw = localStorage.getItem('shiftpos-auth')
    const id = raw ? (JSON.parse(raw)?.user?.user_metadata?.staff_id as string | undefined) : undefined
    if (id) return id
  } catch { /* fall through */ }
  const slow = new Promise<null>(r => setTimeout(() => r(null), 4000))
  const real = supabase.auth.getSession().then(({ data }) => (data.session?.user.user_metadata?.staff_id as string | undefined) ?? null).catch(() => null)
  return Promise.race([real, slow])
}
