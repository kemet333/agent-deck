import { describe, expect, it, vi } from 'vitest'
import { createRecorder } from '../src/renderer/recording'

const mic = () => {
  const tracks = [{ stop: vi.fn() }, { stop: vi.fn() }]
  return { tracks, getTracks: () => tracks }
}
type Mic = ReturnType<typeof mic>
const closed = (m: Mic) => m.tracks.every(t => t.stop.mock.calls.length > 0)
const untouched = (m: Mic) => m.tracks.every(t => t.stop.mock.calls.length === 0)

/** Un grabador con dobles: cada apertura queda pendiente hasta que la prueba la resuelve. */
function setup() {
  const openings: { resolve: (m: Mic) => void; reject: (e: unknown) => void }[] = []
  const stops: ReturnType<typeof vi.fn<(discard: boolean) => void>>[] = []
  const record = vi.fn((_m: Mic, _ended: () => void) => { const stop = vi.fn<(discard: boolean) => void>(); stops.push(stop); return stop })
  const empty = vi.fn(), failed = vi.fn()
  const recorder = createRecorder<Mic>({
    open: () => new Promise<Mic>((resolve, reject) => { openings.push({ resolve, reject }) }),
    record, empty, failed,
  })
  return { recorder, openings, stops, record, empty, failed }
}

const denied = { name: 'NotAllowedError' }

describe('grabación', () => {
  it('cancelar antes de abrir: cierra el micrófono, no graba ni envía', async () => {
    const t = setup(), m = mic()
    const p = t.recorder.start()
    t.recorder.stop(true)
    t.openings[0].resolve(m); await p
    expect(closed(m)).toBe(true)
    expect(t.record).not.toHaveBeenCalled()
    expect(t.empty).not.toHaveBeenCalled()
  })

  it('parar antes de abrir: entrega el audio vacío una vez y cierra el micrófono', async () => {
    const t = setup(), m = mic()
    const p = t.recorder.start()
    t.recorder.stop(false)
    expect(t.empty).toHaveBeenCalledTimes(1)
    t.openings[0].resolve(m); await p
    expect(t.empty).toHaveBeenCalledTimes(1)
    expect(closed(m)).toBe(true)
    expect(t.record).not.toHaveBeenCalled()
  })

  it.each([[[0, 1]], [[1, 0]]])('empezar, cancelar y empezar, abriendo en el orden %j: solo vive la segunda', async order => {
    const t = setup(), mics = [mic(), mic()]
    const first = t.recorder.start()
    t.recorder.stop(true)
    const second = t.recorder.start()
    expect(t.openings).toHaveLength(2)
    const pending = [first, second]
    for (const i of order) { t.openings[i].resolve(mics[i]); await pending[i] }
    expect(closed(mics[0])).toBe(true)
    expect(untouched(mics[1])).toBe(true)
    expect(t.record).toHaveBeenCalledTimes(1)
    expect(t.record).toHaveBeenCalledWith(mics[1], expect.any(Function))
    t.recorder.stop(false)
    expect(t.stops[0]).toHaveBeenCalledWith(false)
    expect(t.empty).not.toHaveBeenCalled()
  })

  it('si la apertura falla después de cancelar, no avisa', async () => {
    const t = setup()
    const p = t.recorder.start()
    t.recorder.stop(true)
    t.openings[0].reject(denied); await p
    expect(t.failed).not.toHaveBeenCalled()
  })

  it.each([[denied, 'denied'], [{ name: 'NotFoundError' }, 'missing']])('si la apertura falla sin cancelar, avisa (%j)', async (error, reason) => {
    const t = setup()
    const p = t.recorder.start()
    t.openings[0].reject(error); await p
    expect(t.failed).toHaveBeenCalledExactlyOnceWith(reason)
    void t.recorder.start()
    expect(t.openings).toHaveLength(2)
  })

  it('si se paró sin cancelar y la apertura falla, avisa', async () => {
    const t = setup()
    const p = t.recorder.start()
    t.recorder.stop(false)
    t.openings[0].reject(denied); await p
    expect(t.failed).toHaveBeenCalledExactlyOnceWith('denied')
  })

  it('si la grabación termina sola, el siguiente empezar vuelve a abrir el micrófono', async () => {
    const t = setup()
    const p = t.recorder.start()
    t.openings[0].resolve(mic()); await p
    t.record.mock.calls[0][1]()
    void t.recorder.start()
    expect(t.openings).toHaveLength(2)
    expect(t.stops[0]).not.toHaveBeenCalled()
  })

  it('el aviso de una grabación vieja ni libera ni corta la nueva', async () => {
    const t = setup(), m = mic()
    const first = t.recorder.start()
    t.openings[0].resolve(mic()); await first
    t.recorder.stop(true)
    const second = t.recorder.start()
    t.openings[1].resolve(m); await second
    t.record.mock.calls[0][1]()
    void t.recorder.start()
    expect(t.openings).toHaveLength(2)
    expect(untouched(m)).toBe(true)
    expect(t.stops[1]).not.toHaveBeenCalled()
    t.recorder.stop(false)
    expect(t.stops[1]).toHaveBeenCalledExactlyOnceWith(false)
    expect(t.empty).not.toHaveBeenCalled()
  })

  it('si falla el grabador o el analizador, cierra el micrófono y avisa', async () => {
    const t = setup(), m = mic()
    t.record.mockImplementationOnce(() => { throw new Error('sin grabador') })
    const p = t.recorder.start()
    t.openings[0].resolve(m); await p
    expect(closed(m)).toBe(true)
    expect(t.failed).toHaveBeenCalledExactlyOnceWith('missing')
    void t.recorder.start()
    expect(t.openings).toHaveLength(2)
  })
})
