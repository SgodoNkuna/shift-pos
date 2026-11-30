import { useEffect, useState } from 'react'
import { useLiveQuery } from 'dexie-react-hooks'
import { actions, db, getMeta, nextOpening } from '../../app/store'
import type { StaffMember } from '../../data/db'
import { displayName } from '../../domain/calc'
import { formatQty, formatRand, parseQty, parseRand, shiftFor } from '../../domain/num'
import { catLabel, Header, useToast } from '../kit'
import { AlertsCard } from '../Alerts'
import { deviceStaffId, supabase } from '../../sync/client'
import { syncNow } from '../../sync/engine'
import { categoryOrder, sortProducts } from '../../domain/order'

/** Someone else's shift is still open. Work together (join), or, if they left without closing, ask Ta Vuyo to take over. */
export function OpenShiftChoice({ owner, shopId, onTakeOver }: { owner: string; shopId: string; onTakeOver: () => void }) {
  const toast = useToast()
  const [busy, setBusy] = useState(false)
  const [status, setStatus] = useState<null | 'waiting' | 'allowed' | 'refused'>(null)
  // Check now and every 15 seconds whether the boss has answered.
  useEffect(() => {
    let live = true
    const check = async () => { const { data } = await supabase!.rpc('my_takeover_status', { p_shop: shopId }); if (live) setStatus((data as typeof status) ?? null) }
    void check(); const t = setInterval(() => void check(), 15000)
    return () => { live = false; clearInterval(t) }
  }, [shopId])
  const join = async (takeOver: boolean) => {
    setBusy(true)
    try {
      const { error } = await supabase!.rpc('join_open_shift', { p_shop: shopId })
      if (error) { toast('Could not join. Check the internet.'); return }
      await syncNow()
      if (takeOver) { toast(`Count the stock and cash, then close ${owner}’s shift`); onTakeOver() } else toast(`Joined ${owner}’s shift`)
    } finally { setBusy(false) }
  }
  const ask = async () => {
    setBusy(true)
    try {
      const { error } = await supabase!.rpc('request_takeover', { p_shop: shopId })
      if (error) { toast('Could not ask. Check the internet.'); return }
      setStatus('waiting'); toast('Asked Ta Vuyo')
    } finally { setBusy(false) }
  }
  return (
    <div className="banner warnb"><b>{owner}’s shift is still open.</b>
      <span>Working together now? Join it and you both sell into the same shift.</span>
      <button className="blk sm primary" disabled={busy} onClick={() => void join(false)}>Join {owner}’s shift</button>
      {status === 'allowed'
        ? <><span><b>Ta Vuyo allowed the take-over.</b> Count the stock and cash, close it with your PIN, then start your shift.</span>
            <button className="blk sm primary" disabled={busy} onClick={() => void join(true)}>Take over and close it</button></>
        : status === 'waiting'
          ? <span><b>Waiting for Ta Vuyo to allow the take-over…</b> This updates by itself. You can call him to speed it up.</span>
          : <>{status === 'refused' && <span><b>Ta Vuyo said no.</b> Wait for {owner} to close it, or call Ta Vuyo.</span>}
              <span>{owner} left without closing? Ta Vuyo must allow a take-over first.</span>
              <button className="blk sm" disabled={busy} onClick={() => void ask()}>Ask Ta Vuyo to take over</button></>}
    </div>)
}

export function ClockIn({ me, shopId, onTakeOver }: { me: StaffMember; shopId: string; onTakeOver: () => void }) {
  const toast = useToast()
  const products = useLiveQuery(() => actions.productsFor(shopId).then(ps => sortProducts(ps.filter(p => p.track !== false && p.active))), [shopId], [])
  const next = useLiveQuery(() => nextOpening(shopId), [shopId])
  const settingFloat = useLiveQuery(() => getMeta<number>('floatCents', 0), [], 0)
  // The float is the cash the last shift left in the drawer (what it counted at close), unless someone types another amount.
  const leftCents = useLiveQuery(async () => (await db.shifts.toArray()).filter(s => s.lockedAt).sort((a, b) => b.lockedAt!.localeCompare(a.lockedAt!))[0]?.cashCountedCents ?? null, [], null)
  const [typedFloat, setTypedFloat] = useState<number | null>(null)
  // The shop leaves a fixed float (e.g. R55) and the rest is taken: when the boss set one, start from it.
  const floatCents = typedFloat ?? (settingFloat > 0 ? settingFloat : leftCents ?? 0)
  const { kind, date } = shiftFor(new Date())
  const cats = categoryOrder(products)
  const [otherOpen, setOtherOpen] = useState<string | null>(null)
  // Only one shift at a time: say whose shift is still open instead of starting a second one.
  useEffect(() => { void (async () => {
    if (!supabase || !(await deviceStaffId())) return
    const { data } = await supabase.rpc('open_shift_owner', { p_shop: shopId })
    setOtherOpen((data as string | null) ?? null)
  })() }, [shopId])
  const [fixing, setFixing] = useState(false)
  const [fix, setFix] = useState<Record<string, number>>({})
  const changed = Object.entries(fix).filter(([id, v]) => v !== (next?.opening[id] ?? 0))
  const start = async () => {
    await actions.openShift({ by: me.id, floatCents, opening: next?.opening ?? {}, corrections: Object.fromEntries(changed), shopId })
    toast(`${kind === 'day' ? 'Day' : 'Night'} shift started`)
  }
  return (
    <div className="main enter">
      <Header title="Clock in" sub={`${kind === 'day' ? 'Day' : 'Night'} shift · ${date} · ${me.name}`} />
      <div className="pad stack">
        {supabase && <AlertsCard me={me} compact />}
        <div className="note">Opening stock comes from the <b>{next?.from ?? '…'}</b>. Count what is really there. If a number is wrong, tap <b>Correct a count</b> at the bottom.</div>
        {!products.length && <div className="banner warnb">No products yet. A manager or the boss adds them first.</div>}
        {cats.map(c => (
          <div className="grp" key={c}><div className="gl">{catLabel(c)}</div>
            {products.filter(p => p.categoryId === c).map(p => {
              const was = next?.opening[p.id] ?? 0
              const now = fix[p.id] ?? was
              return (
                <div className="row" key={p.id} style={{ alignItems: 'center', ...(now !== was ? { color: 'var(--warn)' } : {}) }}>
                  <span>{displayName(p, products)}{now !== was && <span className="small"> · was {formatQty(p, was)}</span>}</span>
                  {fixing
                    ? <input className="cin" inputMode="decimal" aria-label={`Real count ${displayName(p, products)}`} defaultValue={now}
                        onBlur={e => { const v = parseQty(e.target.value); setFix(f => { const n = { ...f }; if (v == null || v === was) delete n[p.id]; else n[p.id] = v; return n }) }} />
                    : <b className="num">{formatQty(p, now)}</b>}
                </div>)
            })}
          </div>))}
        <label className="lbl" htmlFor="ci-float">Cash in the drawer now (your float)</label>
        <input id="ci-float" inputMode="decimal" placeholder="R" key={`f:${leftCents}`} defaultValue={floatCents ? floatCents / 100 : ''}
          onBlur={e => { const v = e.target.value.trim(); setTypedFloat(v === '' ? null : parseRand(v)) }} />
        <span className="muted small">{settingFloat > 0 ? `The float is ${formatRand(settingFloat)}${leftCents != null && leftCents !== settingFloat ? ` (the last shift counted ${formatRand(leftCents)}; the rest is taken)` : ''}. ` : leftCents != null ? `The last shift left ${formatRand(leftCents)}. ` : ''}If the drawer has a different amount, count it and type what is really there.</span>
        {changed.length > 0 && <div className="banner warnb">{changed.length} count{changed.length > 1 ? 's' : ''} changed. This goes on the shift report with your name.</div>}
        {otherOpen && <OpenShiftChoice owner={otherOpen} shopId={shopId} onTakeOver={onTakeOver} />}
        <button className="blk primary" onClick={start} disabled={!next || !!otherOpen}>Confirm &amp; start shift</button>
        <button className="blk ghost" onClick={() => setFixing(!fixing)}>{fixing ? 'Done correcting' : 'Correct a count'}</button>
      </div>
    </div>
  )
}
