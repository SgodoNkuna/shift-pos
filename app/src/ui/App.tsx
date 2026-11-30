import { useEffect, useState } from 'react'
import { useLiveQuery } from 'dexie-react-hooks'
import { currentShop, db, DEMO_LOGINS, getMeta, setMeta, getShops, openShiftNow, resetPhone, setCurrentShop, startDemo } from '../app/store'
import { DEFAULT_SHOP } from '../domain/types'
import type { StaffMember } from '../data/db'
import { BrandMark, PinPad, Sheet, ToastHost, useShiftData, useStaff, useToast } from './kit'
import { Setup } from './screens/Setup'
import { ClockIn, OpenShiftChoice } from './screens/ClockIn'
import { Sell } from './screens/Sell'
import { StockIn } from './screens/StockIn'
import { StockOut } from './screens/StockOut'
import { Expense } from './screens/Expense'
import { ClockOut } from './screens/ClockOut'
import { Report } from './screens/Report'
import { People } from './screens/People'
import { Settings } from './screens/Settings'
import { Products } from './screens/Products'
import { Reports } from './screens/Reports'
import { Join, Welcome } from './screens/Join'
import { IosSetup } from './screens/IosSetup'
import { isInstalled, isIos } from '../push/push'
import { Overview } from './screens/Overview'
import { deviceStaffId, supabase } from '../sync/client'
import { onSync, startSync, syncNow, syncState, type SyncState } from '../sync/engine'

import { AlertsCard } from './Alerts'
import { Restock } from './Restock'
import { Schedule } from './screens/Schedule'
import { DEMO_ONLY } from '../app/brand'

type Tab = 'sell' | 'in' | 'out' | 'exp' | 'close'
const TABS: [Tab, string][] = [['sell', 'Sell'], ['in', 'In'], ['out', 'Out'], ['exp', 'Expense'], ['close', 'Close']]

function Clock() {
  const [now, setNow] = useState(new Date())
  useEffect(() => { const t = setInterval(() => setNow(new Date()), 30_000); return () => clearInterval(t) }, [])
  return <span className="num">{now.toLocaleTimeString('en-ZA', { hour: '2-digit', minute: '2-digit', timeZone: 'Africa/Johannesburg' })}</span>
}

function SyncLabel() {
  const [s, setS] = useState<SyncState>(syncState())
  useEffect(() => onSync(setS), [])
  const demo = useLiveQuery(() => getMeta<boolean>('demo', false), [], false)
  if (demo) return <span className="net off" title="Demo: saved on this phone only, never sent to the shop."><i />Demo</span>
  const text = s.mode === 'phone' ? 'On phone' : s.mode === 'online' ? (s.waiting ? `Sending ${s.waiting}` : 'Synced')
    : s.mode === 'offline' ? `Offline${s.waiting ? ` · ${s.waiting} waiting` : ''}` : 'Sync problem'
  const tip = s.mode === 'phone' ? 'Saved on this phone only.' : s.mode === 'online' ? 'Saved and shared with the boss.' : 'Saved on this phone. It sends when the internet is back.'
  if (s.mode === 'signed-out') return <span className="net off bad" title="This phone is no longer signed in to the shop."><i style={{ background: 'var(--bad)' }} />Signed out</span>
  if (s.refused) return <span className="net off bad" title="The server refused a change. Tell the manager; it is listed in the change log on this phone."><i style={{ background: 'var(--bad)' }} />{s.refused} not saved</span>
  return <span className={`net ${s.mode === 'online' ? '' : 'off'}`} title={tip}><i />{text}</span>
}

const joinToken = new URLSearchParams(location.search).get('join')

/** A message from the shop to some roles (settings key 'notice'), shown until the person taps Got it. */
interface Fix { shiftId: string; label: string; set: Record<string, number | null> }
interface Notice { id: string; text: string; to?: string[]; action?: 'schedule'; fixes?: Fix[] }
function NoticeBanner({ me, onSchedule }: { me: StaffMember; onSchedule: () => void }) {
  const toast = useToast()
  const [busy, setBusy] = useState(false)
  const n = useLiveQuery(() => getMeta<Notice | null>('notice', null), [], null)
  const seen = useLiveQuery(() => n ? getMeta<boolean>(`noticeSeen:${n.id}:${me.id}`, false) : true, [n?.id, me.id], true)
  if (!n || seen || (n.to && !n.to.includes(me.role))) return null
  const done = () => void setMeta(`noticeSeen:${n.id}:${me.id}`, true)
  // Corrections to locked shifts: only the boss may change a locked shift, so the boss approves them here with one tap.
  const fixes = me.role === 'boss' ? n.fixes ?? [] : []
  const approve = async () => {
    setBusy(true)
    try {
      for (const f of fixes) {
        const { error } = await supabase!.from('shifts').update(f.set).eq('id', f.shiftId)
        if (error) { toast(`Could not correct ${f.label}. Check the internet and try again.`); return }
      }
      await supabase!.from('audit').insert({ by_staff: me.id, action: 'boss_fix', ref: n.id, detail: { fixes } })
      await supabase!.from('settings').update({ value: { ...n, fixes: [] } }).eq('key', 'notice')
      await syncNow(); done(); toast('Corrections saved')
    } finally { setBusy(false) }
  }
  return (
    <div className="banner okb2" style={{ margin: '8px 16px' }}>
      <span style={{ whiteSpace: 'pre-line' }}>{n.text}</span>
      {fixes.length > 0 && <ul style={{ margin: 0, paddingLeft: 18 }}>{fixes.map(f => <li key={f.shiftId}>{f.label}</li>)}</ul>}
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
        {fixes.length > 0 && <button className="blk sm primary" disabled={busy} onClick={() => void approve()}>Approve corrections</button>}
        {n.action === 'schedule' && <button className={`blk sm ${fixes.length ? '' : 'primary'}`} onClick={() => { if (!fixes.length) done(); onSchedule() }}>Open the schedule</button>}
        {!fixes.length && <button className="blk sm" onClick={done}>Got it</button>}
      </div>
    </div>)
}

/** The boss: take-over requests waiting for an answer. */
function TakeoverRequests({ me }: { me: StaffMember }) {
  const toast = useToast()
  const staff = useStaff()
  const [rows, setRows] = useState<{ id: string; requested_by: string; requested_at: string; shift_id: string }[]>([])
  const load = async () => {
    const { data } = await supabase!.from('takeover_requests').select('id, requested_by, requested_at, shift_id').is('allowed', null).order('requested_at')
    setRows((data as typeof rows) ?? [])
  }
  useEffect(() => { void load(); const t = setInterval(() => void load(), 20000); return () => clearInterval(t) }, [])
  const shifts = useLiveQuery(() => db.shifts.toArray(), [], [])
  if (me.role !== 'boss' || !rows.length) return null
  const name = (id?: string) => staff.find(s => s.id === id)?.name ?? 'Someone'
  const decide = async (id: string, allow: boolean) => {
    const { error } = await supabase!.rpc('decide_takeover', { p_request: id, p_allow: allow })
    if (error) toast('Could not answer. Check the internet.'); else toast(allow ? 'Take-over allowed' : 'Take-over refused')
    void load()
  }
  return <>{rows.map(r => {
    const sh = shifts.find(s => s.id === r.shift_id)
    return (
      <div key={r.id} className="banner warnb" style={{ margin: '8px 16px' }}>
        <b>{name(r.requested_by)} asks to take over {name(sh?.openedBy)}’s {sh ? `${sh.kind} shift ${sh.date}` : 'open shift'}.</b>
        <span>{name(sh?.openedBy)} did not close it. If you allow it, {name(r.requested_by)} counts the stock and cash and closes it alone.</span>
        <div style={{ display: 'flex', gap: 8 }}>
          <button className="blk sm primary" onClick={() => void decide(r.id, true)}>Allow</button>
          <button className="blk sm badb" onClick={() => void decide(r.id, false)}>Refuse</button>
        </div>
      </div>)
  })}</>
}

function Shell() {
  const staffCount = useLiveQuery(() => db.staff.count())
  const [deviceId, setDeviceId] = useState<string | null | undefined>(supabase ? undefined : null)
  const [leadTill, setLeadTill] = useState(false)
  const [reports, setReports] = useState(false)
  useEffect(() => { if (supabase) { void deviceStaffId().then(setDeviceId); startSync() } }, [])
  const staff = useStaff()
  const [me, setMe] = useState<StaffMember | null>(null)
  const [tab, setTab] = useState<Tab>('sell')
  const [reportId, setReportId] = useState<string | null>(null)
  const [autoSend, setAutoSend] = useState(false)
  const [menu, setMenu] = useState<null | 'menu' | 'people' | 'settings' | 'products' | 'restock' | 'schedule'>(null)
  const shopId = useLiveQuery(() => currentShop(), [], DEFAULT_SHOP)
  const shops = useLiveQuery(() => getShops(), [], [])
  const open = useLiveQuery(() => openShiftNow(shopId), [shopId], undefined)
  // Staff work in their own shop; the boss and managers choose (Menu → Shop).
  useEffect(() => { if (me && me.role === 'employee' && (me.shopId ?? DEFAULT_SHOP) !== shopId) void setCurrentShop(me.shopId ?? DEFAULT_SHOP) }, [me, shopId])
  const data = useShiftData(reportId ?? open?.id)
  const lastLocked = useLiveQuery(async () => (await db.shifts.toArray()).filter(s => s.lockedAt).sort((a, b) => b.lockedAt!.localeCompare(a.lockedAt!))[0]?.id, [], undefined)
  const stockData = useShiftData(open?.id ?? lastLocked)
  const pending = data?.moves.filter(m => m.kind === 'out' && m.status === 'pending').length ?? 0
  const signOut = () => { setMe(null); setReportId(null); setTab('sell'); setMenu(null); setLeadTill(false); setReports(false) }
  const lead = me != null && me.role !== 'employee'
  const [signedOut, setSignedOut] = useState(false)
  useEffect(() => onSync(s => setSignedOut(s.mode === 'signed-out')), [])
  const demo = useLiveQuery(() => getMeta<boolean>('demo', false), [], false)

  if (staffCount === undefined || deviceId === undefined) return null
  ;(window as unknown as { __shiftposReady?: boolean }).__shiftposReady = true
  const bar = (
    <div className="sbar">
      <Clock />
      <span>{me ? `${me.name} · ${me.role}${shops.length > 1 ? ` · ${shops.find(s => s.id === shopId)?.short ?? shopId}` : ''}` : ''}</span>
      <SyncLabel />
      {me && <button className="linkbtn" onClick={() => setMenu('menu')}>Menu</button>}
    </div>)

  let body
  const unfinished = !!deviceId && staff.length > 0 && !staff.find(s => s.id === deviceId)?.pinHash
  if (joinToken && !me && !deviceId && isIos() && !isInstalled() && !DEMO_ONLY) body = <IosSetup token={joinToken} />
  else if ((joinToken || unfinished) && !me) body = <Join token={joinToken} onDone={m => { setDeviceId(m.id); setMe(m) }} />
  else if (staffCount === 0) body = supabase || DEMO_ONLY ? <Welcome onDemo={() => void startDemo()} /> : <Setup onDone={setMe} />
  else if (!me) body = (
    <div className="main enter"><div className="pad stack pinwrap">
      <BrandMark />
      <PinPad people={deviceId ? staff.filter(s => s.id === deviceId) : staff} onOk={m => setMe(m)} />
      {demo && <div className="note small" style={{ textAlign: 'left', width: '100%' }}><b>Demo logins</b><br />
        {DEMO_LOGINS.map(d => <span key={d.name}>{d.name} ({d.role}): PIN <b className="num">{d.pin}</b><br /></span>)}</div>}
    </div></div>)
  else if (reportId && data) body = <Report data={data} me={me} autoSend={autoSend} onDone={() => { setAutoSend(false); if (lead) { setReportId(null); setLeadTill(false) } else signOut() }} />
  else if (lead && reports) body = <Reports me={me} shopId={shopId} onOpenReport={id => { setReports(false); setReportId(id) }} />
  else if (lead && !leadTill && !(open && open.openedBy === me.id))
    body = <Overview me={me} shopId={shopId} onStartShift={() => setLeadTill(true)} onOpenReport={id => setReportId(id)} onReports={() => setReports(true)} />
  else if (!open) body = <ClockIn me={me} shopId={shopId} onTakeOver={() => setTab('close')} />
  else if (open.openedBy !== me.id && !open.helpers?.includes(me.id) && me.role === 'employee') body = (
    <div className="main"><div className="pad stack">
      {supabase && deviceId
        ? <OpenShiftChoice owner={staff.find(s => s.id === open.openedBy)?.name ?? 'Someone'} shopId={shopId} onTakeOver={() => setTab('close')} />
        : <div className="banner warnb">{staff.find(s => s.id === open.openedBy)?.name ?? 'Someone'}’s shift is still open. They clock out first, with you there to count and enter your PIN.</div>}
      <button className="blk" onClick={signOut}>Sign out</button></div></div>)
  else if (!data) body = null
  else body = <>
    {tab === 'sell' && <Sell data={data} me={me} />}
    {tab === 'in' && <StockIn data={data} me={me} />}
    {tab === 'out' && <StockOut data={data} me={me} />}
    {tab === 'exp' && <Expense data={data} me={me} />}
    {tab === 'close' && <ClockOut data={data} me={me} onLocked={(id, send) => { setAutoSend(!!send); setReportId(id) }} />}
    <nav className="nav">{TABS.map(([k, l]) =>
      <button key={k} className={tab === k ? 'on' : ''} aria-current={tab === k} onClick={() => setTab(k)}>{l}
        {k === 'out' && pending > 0 && <span className="badge">{pending}</span>}</button>)}</nav>
  </>

  return (
    <div className="shell">
      {bar}
      {signedOut && <div className="banner" style={{ margin: '8px 16px', borderColor: 'var(--bad)', color: 'var(--bad)' }}><b>This phone was signed out of the shop.</b> Nothing is lost: your sales and counts stay on this phone. Ask the manager for a new setup link and open it on this phone.</div>}
      {me && supabase && deviceId && <TakeoverRequests me={me} />}
      {me && lead && supabase && deviceId && <div style={{ margin: '8px 16px' }}><AlertsCard me={me} compact ask /></div>}
      {me && <NoticeBanner me={me} onSchedule={() => setMenu('schedule')} />}
      {body}
      {menu === 'menu' && me && <Sheet title="Menu" onClose={() => setMenu(null)}>
        {lead && <button className="blk" onClick={() => { setLeadTill(false); setReportId(null); setReports(false); setMenu(null) }}>Overview</button>}
        {lead && <button className="blk" onClick={() => { setReports(true); setReportId(null); setMenu(null) }}>Reports</button>}
        {lead && <button className="blk" onClick={() => setMenu('people')}>People</button>}
        {lead && <button className="blk" onClick={() => setMenu('products')}>Products &amp; prices</button>}
        {me.role === 'boss' && <button className="blk" onClick={() => setMenu('settings')}>Settings</button>}
        <button className="blk" onClick={() => setMenu('schedule')}>{lead ? 'Schedule' : 'My shifts'}</button>
        {stockData && <button className="blk" onClick={() => setMenu('restock')}>Restock list</button>}
        {lead && shops.length > 1 && <div className="block"><div className="lbl">Shop</div>
          <div className="seg" style={{ gridTemplateColumns: `repeat(${shops.length}, 1fr)` }}>{shops.map(s =>
            <button key={s.id} className={s.id === shopId ? 'on' : ''} onClick={() => { void setCurrentShop(s.id); setReportId(null); setLeadTill(false); setMenu(null) }}>{s.short}</button>)}</div></div>}
        <AlertsCard me={me} />
        {!deviceId && (supabase || DEMO_ONLY) && <button className="blk badb" onClick={() => void resetPhone()}>{demo ? 'Leave the demo' : 'Leave test mode'} (wipes this phone)</button>}
        <button className="blk" onClick={signOut}>Sign out</button>
      </Sheet>}
      {menu === 'schedule' && me && <Schedule me={me} shopId={shopId} onClose={() => setMenu(null)} />}
      {menu === 'restock' && me && stockData && <Restock data={stockData} by={me.name} onClose={() => setMenu(null)} />}
      {menu === 'people' && me && <People me={me} onClose={() => setMenu(null)} />}
      {menu === 'settings' && me?.role === 'boss' && <Settings onClose={() => setMenu(null)} />}
      {menu === 'products' && me && me.role !== 'employee' && <Products me={me} onClose={() => setMenu(null)} />}
    </div>)
}

export default function App() {
  return <ToastHost><Shell /></ToastHost>
}
