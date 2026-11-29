import { expect, it } from 'vitest'
import { shiftEnd, shiftStart } from './num'

it('day shift runs 08:00-20:00 and night 20:00 to 08:00 next day (Johannesburg)', () => {
  expect(shiftStart('2026-11-28', 'day').toISOString()).toBe('2026-11-28T06:00:00.000Z')
  expect(shiftEnd('2026-11-28', 'day').toISOString()).toBe('2026-11-28T18:00:00.000Z')
  expect(shiftStart('2026-11-28', 'night').toISOString()).toBe('2026-11-28T18:00:00.000Z')
  expect(shiftEnd('2026-11-30', 'night').toISOString()).toBe('2026-12-01T06:00:00.000Z')
})
