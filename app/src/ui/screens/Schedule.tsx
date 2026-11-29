import { useEffect, useState } from 'react'
import { getMeta, setMeta } from '../../app/store'
import type { StaffMember } from '../../data/db'
import { DEFAULT_SHOP } from '../../domain/types'
import { deviceStaffId, supabase } from '../../sync/client'
import { Sheet, useStaff, useToast } from '../kit'

export interface RosterRow { id?: string; shopId: string; date: string; kind: 'day' | 'night'; staffId: string }

/** Where the schedule lives: on the server for a signed-in phone, on this phone in the demo. */
async function online() { return !!supabase && !!(await deviceStaffId()) }
export async function loadRoster(shopId: string, from: string, to: string): Promise<RosterRow[]> {
  if (await online()) {
    const { data, error } = await supabase!.from('roster').select('id, shop_id, date, kind, staff_id').eq('shop_id', shopId).gte('date', from).lte('date', to)
    if (error) throw error
    return (data ?? []).map(r => ({ id: r.id, shopId: r.shop_id, date: r.date, kind: r.kind, staffId: r.staff_id }))
  }
  return (await getMeta<RosterRow[]>('roster', [])).filter(r => r.shopId === shopId && r.date >= from && r.date <= to)
}
async function setOnRoster(row: RosterRow, on: boolean, by: string) {
  if (await online()) {
    const q = on
      ? supabase!.from('roster').insert({ shop_id: row.shopId, date: row.date, kind: row.kind, staff_id: row.staffId, created_by: by })
      : supabase!.from('roster').delete().match({ shop_id: row.shopId, date: row.date, kind: row.kind, staff_id: row.staffId })
    const { error } = await q
    if (error) throw error
    return
  }
  const all = await getMeta<RosterRow[]>('roster', [])
  const same = (r: RosterRow) => r.shopId === row.shopId && r.date === row.date && r.kind === row.kind && r.staffId === row.staffId
  await setMeta('roster', on ? [...all.filter(r => !same(r)), row] : all.filter(r => !same(r)))
}

const ymd = (d: Date) => d.toLocaleDateString('en-CA', { timeZone: 'Africa/Johannesburg' })
const addDays = (s: string, n: number) => { const d = new Date(`${s}T12:00:00+02:00`); d.setUTCDate(d.getUTCDate() + n); return ymd(d) }
const label = (s: string) => new Date(`${s}T12:00:00+02:00`).toLocaleDateString('en-ZA', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'Africa/Johannesburg' })

/** Who works which shift this week. Managers and the boss edit; everyone else sees it. */
export function Schedule({ me, shopId = DEFAULT_SHOP, onClose }: { me: StaffMember; shopId?: string; onClose: () => void }) {
  const toast = useToast()
  const staff = useStaff()
  const lead = me.role !== 'employee'
  const [start, setStart] = useState(() => ymd(new Date()))
  const end = addDays(start, 6)
  const [rows, setRows] = useState<RosterRow[] | null>(null)
  const [pick, setPick] = useState<null | { date: string; kind: 'day' | 'night' }>(null)
  const [busy, setBusy] = useState(false)
  const reload = () => loadRoster(shopId, start, end).then(setRows).catch(() => { setRows([]); toast('Could not load the schedule. Check the internet.') })
  useEffect(() => { void reload() }, [start, shopId]) // eslint-disable-line react-hooks/exhaustive-deps
  const days = Array.from({ length: 7 }, (_, i) => addDays(start, i))
  // First names, unless two people share one.
  const name = (id: string) => { const full = staff.find(s => s.id === id)?.name ?? '?'; const f = full.split(' ')[0]; return staff.filter(s => s.name.split(' ')[0] === f).length > 1 ? full : f }
  const who = (date: string, kind: 'day' | 'night') => (rows ?? []).filter(r => r.date === date && r.kind === kind)
  // People who can be put on this shop's schedule: its staff, plus managers and the boss.
  const pool = staff.filter(s => (s.shopId ?? DEFAULT_SHOP) === shopId || s.role !== 'employee')
  const toggle = async (staffId: string) => {
    if (!pick) return
    const on = !who(pick.date, pick.kind).some(r => r.staffId === staffId)
    setBusy(true)
    try { await setOnRoster({ shopId, date: pick.date, kind: pick.kind, staffId }, on, me.id); await reload() }
    catch { toast('Could not save. Check the internet.') } finally { setBusy(false) }
  }
  const mine = (rows ?? []).filter(r => r.staffId === me.id).sort((a, b) => (a.date + a.kind).localeCompare(b.date + b.kind))
  return (
    <Sheet title="Schedule" onClose={onClose}>
      <div className="two">
        <button className="blk sm" onClick={() => setStart(addDays(start, -7))}>← Last week</button>
        <button className="blk sm" onClick={() => setStart(addDays(start, 7))}>Next week →</button>
      </div>
      {!lead && <div className="note small">{mine.length ? <>Your shifts: <b>{mine.map(r => `${label(r.date)} ${r.kind === 'day' ? 'Day' : 'Night'}`).join(', ')}</b></> : 'You are not on the schedule this week.'}</div>}
      <div className="sched" role="table" aria-label="Schedule">
        <div className="sched-row sched-head" role="row"><span /><span>Day 08–20</span><span>Night 20–08</span></div>
        {days.map(d => (
          <div className="sched-row" role="row" key={d}>
            <span className="sched-date">{label(d)}</span>
            {(['day', 'night'] as const).map(k => {
              const ppl = who(d, k)
              const me_ = ppl.some(r => r.staffId === me.id)
              return <button key={k} className={`sched-cell ${me_ ? 'me' : ''} ${ppl.length ? '' : 'empty'}`} disabled={!lead}
                onClick={() => setPick({ date: d, kind: k })} aria-label={`${label(d)} ${k}: ${ppl.map(r => name(r.staffId)).join(', ') || 'nobody'}`}>
                {rows === null ? '…' : ppl.length ? ppl.map(r => name(r.staffId)).join(', ') : lead ? '+ Add' : '—'}
              </button>
            })}
          </div>))}
      </div>
      {lead && <span className="muted small">Tap a shift to choose who works it. Each person gets a reminder 1 hour before, and you're told if someone hasn't clocked in 30 minutes after the start.</span>}
      {pick && <Sheet title={`${label(pick.date)} · ${pick.kind === 'day' ? 'Day' : 'Night'}`} onClose={() => setPick(null)}>
        <div className="chips">{pool.map(s => {
          const on = who(pick.date, pick.kind).some(r => r.staffId === s.id)
          return <button key={s.id} className={`chip ${on ? 'on' : ''}`} disabled={busy} onClick={() => void toggle(s.id)}>{on ? '✓ ' : ''}{name(s.id)}</button>
        })}</div>
        <button className="blk" onClick={() => setPick(null)}>Done</button>
      </Sheet>}
    </Sheet>)
}
