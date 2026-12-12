import { useCallback, useEffect, useMemo, useState } from 'react'

/** 顶栏导航：避开线答/片从/环队/证阶/稳网已用名 */
const NAV = [
  '桥口看板',
  '相位走带',
  '齐拍拒写',
  '字格镜面',
  '激励校核',
  '合成立检',
  '工况表',
  '收工札',
]

async function api(path, opts) {
  const res = await fetch(path, {
    headers: { 'Content-Type': 'application/json' },
    ...opts,
  })
  if (!res.ok) {
    const t = await res.text()
    throw new Error(t || res.statusText)
  }
  return res.json()
}

function Badge({ ok, text }) {
  return <span className={`badge ${ok ? 'ok' : 'bad'}`}>{text}</span>
}

function WaveStrip({ rows, field, title, hiWhen }) {
  const cells = (rows || []).slice(-72)
  return (
    <div className="wave-strip">
      <div className="label">{title}</div>
      <div className="cells" aria-label={title}>
        {cells.length === 0 && <span className="muted">暂无节拍</span>}
        {cells.map((r, i) => {
          const v = String(r[field] ?? '')
          const hi = hiWhen ? hiWhen(v) : v === '是' || v === '1'
          return <span key={i} className={`cell ${hi ? 'hi' : 'lo'}`} title={`${title}=${v}`} />
        })}
      </div>
    </div>
  )
}

export default function App() {
  const [page, setPage] = useState('桥口看板')
  const [busy, setBusy] = useState(false)
  const [flash, setFlash] = useState('')
  const [status, setStatus] = useState(null)
  const [catalog, setCatalog] = useState(null)
  const [bridge, setBridge] = useState(null)
  const [regs, setRegs] = useState(null)
  const [wave, setWave] = useState(null)
  const [limits, setLimits] = useState(null)
  const [cases, setCases] = useState([])
  const [caseRows, setCaseRows] = useState([])
  const [exportText, setExportText] = useState('')

  const refreshStatus = useCallback(async () => {
    setStatus(await api('/api/status'))
  }, [])

  const loadPage = useCallback(
    async (name) => {
      setBusy(true)
      setFlash('')
      try {
        if (name === '桥口看板' || name === '收工札') await refreshStatus()
        if (name === '桥口看板') {
          setCatalog(await api('/api/catalog'))
          setBridge(await api('/api/bridge'))
        }
        if (name === '相位走带' || name === '激励校核' || name === '齐拍拒写') {
          setWave(await api('/api/wave'))
          setBridge(await api('/api/bridge'))
        }
        if (name === '字格镜面') {
          setRegs(await api('/api/regs'))
          setCatalog(await api('/api/catalog'))
        }
        if (name === '合成立检') {
          const r = await api('/api/limits')
          setLimits(r.门槛)
        }
        if (name === '工况表') {
          const d = await api('/api/cases')
          setCases(d.用例 || [])
        }
      } catch (e) {
        setFlash(String(e.message || e))
      } finally {
        setBusy(false)
      }
    },
    [refreshStatus],
  )

  useEffect(() => {
    loadPage(page)
  }, [page, loadPage])

  useEffect(() => {
    refreshStatus().catch(() => {})
  }, [refreshStatus])

  const rows = useMemo(() => wave?.节拍 || [], [wave])

  async function runSim() {
    setBusy(true)
    setFlash('')
    try {
      const r = await api('/api/sim/run', { method: 'POST' })
      setWave({ 节拍: r.仿真?.节拍 || [], 摘要: r.仿真?.日志摘要, 通过: r.仿真?.通过 })
      setLimits(r.门槛)
      setFlash(r.仿真?.日志摘要 || '仿真完成')
      await refreshStatus()
      setBridge(await api('/api/bridge'))
      setRegs(await api('/api/regs'))
    } catch (e) {
      setFlash(String(e.message || e))
    } finally {
      setBusy(false)
    }
  }

  async function runSynth() {
    setBusy(true)
    setFlash('')
    try {
      const r = await api('/api/synth/run', { method: 'POST' })
      setLimits(r.门槛)
      setFlash(r.综合?.说明 || '综合完成')
      await refreshStatus()
    } catch (e) {
      setFlash(String(e.message || e))
    } finally {
      setBusy(false)
    }
  }

  async function runCase(code) {
    setBusy(true)
    setFlash('')
    try {
      const r = await api('/api/case/run', {
        method: 'POST',
        body: JSON.stringify({ 编号: code }),
      })
      const row = r.结果
      setCaseRows((prev) => {
        const rest = prev.filter((x) => x.编号 !== row.编号)
        return [...rest, row]
      })
      setLimits(r.门槛)
      setFlash(`${row.标题}：${row.核对通过 ? '通过' : '未过'}`)
      await refreshStatus()
    } catch (e) {
      setFlash(String(e.message || e))
    } finally {
      setBusy(false)
    }
  }

  async function runAllCases() {
    setBusy(true)
    setFlash('')
    try {
      const r = await api('/api/case/run-all', { method: 'POST' })
      setCaseRows(r.结果列表 || [])
      setLimits(r.门槛)
      setFlash(r.整批通过 ? '工况表整批通过' : `工况表未过 ${r.未过条数} 条`)
      await refreshStatus()
    } catch (e) {
      setFlash(String(e.message || e))
    } finally {
      setBusy(false)
    }
  }

  async function doExport() {
    setBusy(true)
    setFlash('')
    try {
      const r = await api('/api/export/summary')
      setExportText(r.正文 || '')
      setFlash(r.整包通过 ? '收工札已生成：整包通过' : '收工札已生成：整包未过')
      setPage('收工札')
      await refreshStatus()
    } catch (e) {
      setFlash(String(e.message || e))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="app">
      <header className="topbar">
        <div className="brand">
          <h1>册从</h1>
          <p>选通桥 · 建立访问相 · 齐拍拒写 · 字格观测台</p>
        </div>
        <nav className="nav-row" aria-label="主导航">
          {NAV.map((name) => (
            <button
              key={name}
              type="button"
              className={page === name ? 'active' : ''}
              onClick={() => setPage(name)}
            >
              {name}
            </button>
          ))}
        </nav>
      </header>

      <div className="toolbar">
        <button type="button" disabled={busy} onClick={runSim}>
          执行激励校核
        </button>
        <button type="button" className="secondary" disabled={busy} onClick={runSynth}>
          运行合成立检
        </button>
        <button type="button" className="secondary" disabled={busy} onClick={doExport}>
          导出收工札
        </button>
        <div className="chips">
          <span className="chip">
            仿真 <strong>{status?.仿真次数 ?? '—'}</strong>
          </span>
          <span className="chip">
            综合 <strong>{status?.综合次数 ?? '—'}</strong>
          </span>
          <span className="chip">
            工况 <strong>{status?.用例次数 ?? '—'}</strong>
          </span>
          <span className="chip">
            异常 <strong>{status?.进程异常 ?? '—'}</strong>
          </span>
          <span className="chip">
            工具{' '}
            <strong>
              {status?.仿真器就绪 ? '仿真就绪' : '仿真缺失'}
              {' · '}
              {status?.综合器就绪 ? '综合就绪' : '综合缺失'}
            </strong>
          </span>
        </div>
      </div>
      <div className="flash">{flash || (busy ? '处理中…' : ' ')}</div>

      <div className="content">
        {page === '桥口看板' && (
          <div className="grid-2">
            <section className="panel">
              <h2>桥口看板</h2>
              <p className="muted">{status?.说明 || catalog?.说明 || '加载中…'}</p>
              <h3>桥口档</h3>
              <div className="bridge-list">
                {(catalog?.桥口 || []).map((b) => (
                  <div className="bridge-item" key={b.编号}>
                    <strong>
                      {b.桥口名}（{b.编号}）
                    </strong>
                    <div>等待拍数：{b.等待拍数}</div>
                    <div>字格数：{b.字格数}</div>
                    <div className="muted">{b.说明}</div>
                  </div>
                ))}
              </div>
            </section>
            <section className="panel">
              <h2>最近桥口快照</h2>
              {bridge?.最近节拍 ? (
                <table>
                  <tbody>
                    <tr>
                      <th>相位</th>
                      <td>{bridge.最近节拍.相位}</td>
                    </tr>
                    <tr>
                      <th>选通</th>
                      <td>{bridge.最近节拍.选通}</td>
                    </tr>
                    <tr>
                      <th>访问使能</th>
                      <td>{bridge.最近节拍.访问使能}</td>
                    </tr>
                    <tr>
                      <th>齐拍</th>
                      <td>{bridge.最近节拍.齐拍}</td>
                    </tr>
                    <tr>
                      <th>拒写</th>
                      <td>{bridge.最近节拍.拒写}</td>
                    </tr>
                    <tr>
                      <th>址字</th>
                      <td className="mono">{bridge.最近节拍.址字}</td>
                    </tr>
                  </tbody>
                </table>
              ) : (
                <p className="muted">尚未仿真，点上方「执行激励校核」。</p>
              )}
              <p className="muted">{bridge?.说明}</p>
              <Badge ok={!!bridge?.仿真通过} text={bridge?.仿真通过 ? '最近仿真通过' : '最近仿真未过或未跑'} />
            </section>
          </div>
        )}

        {page === '相位走带' && (
          <section className="panel">
            <h2>相位走带</h2>
            <p className="muted">{wave?.摘要 || '展示仿真导出的建立/访问相位节拍，不堆原始结构数据。'}</p>
            <WaveStrip rows={rows} field="选通" title="选通" />
            <WaveStrip rows={rows} field="访问使能" title="访问使能" />
            <WaveStrip rows={rows} field="齐拍" title="齐拍" />
            <WaveStrip rows={rows} field="拒写" title="拒写" />
            <div className="timeline">
              {rows.length === 0 && <div className="row"><span>#</span><span className="muted">暂无节拍行</span></div>}
              {rows.map((r) => (
                <div className="row" key={r.序号}>
                  <span>#{r.序号}</span>
                  <span>
                    {r.相位} · 选通 {r.选通} · 使能 {r.访问使能} · 写向 {r.写向} · 齐拍 {r.齐拍} · 拒写{' '}
                    {r.拒写} · 址 {r.址字} · 掩 {r.字节掩} · 甲 {r.数据甲} · 标志 {r.事件标志}
                  </span>
                </div>
              ))}
            </div>
          </section>
        )}

        {page === '齐拍拒写' && (
          <section className="panel">
            <h2>齐拍拒写</h2>
            <p className="muted">
              观察访问相是否准时齐拍、只读与越界是否点亮拒写。页面只列可读状态，不展示原始报文堆栈。
            </p>
            <table>
              <thead>
                <tr>
                  <th>序号</th>
                  <th>相位</th>
                  <th>齐拍</th>
                  <th>拒写</th>
                  <th>写向</th>
                  <th>事件标志</th>
                </tr>
              </thead>
              <tbody>
                {rows.slice(-28).map((r) => (
                  <tr key={r.序号}>
                    <td>{r.序号}</td>
                    <td>{r.相位}</td>
                    <td>{r.齐拍}</td>
                    <td>{r.拒写}</td>
                    <td>{r.写向}</td>
                    <td className="mono">{r.事件标志}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            {rows.length === 0 && <p className="muted">请先执行激励校核。</p>}
          </section>
        )}

        {page === '字格镜面' && (
          <section className="panel">
            <h2>字格镜面</h2>
            <p className="muted">{regs?.说明}</p>
            <table>
              <thead>
                <tr>
                  <th>名称</th>
                  <th>值</th>
                </tr>
              </thead>
              <tbody>
                {(regs?.映像 || []).map((x) => (
                  <tr key={x.名称}>
                    <td>{x.名称}</td>
                    <td className="mono">{x.值}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            <p>
              齐拍：{regs?.齐拍 ?? '—'} · 拒写：{regs?.拒写 ?? '—'}
            </p>
            <h3>字格说明</h3>
            <table>
              <thead>
                <tr>
                  <th>格号</th>
                  <th>字址</th>
                  <th>名称</th>
                  <th>可写</th>
                  <th>说明</th>
                </tr>
              </thead>
              <tbody>
                {(catalog?.字格 || []).map((r) => (
                  <tr key={r.格号}>
                    <td>{r.格号}</td>
                    <td className="mono">{r.字址}</td>
                    <td>{r.名称}</td>
                    <td>{r.可写}</td>
                    <td>{r.说明}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
        )}

        {page === '激励校核' && (
          <section className="panel">
            <h2>激励校核</h2>
            <p className="muted">以测试台断言与节拍末态为准。完整相位见「相位走带」。</p>
            <p>
              <Badge ok={!!wave?.通过} text={wave?.通过 ? '仿真通过' : '仿真未过或未跑'} />
            </p>
            <p>{wave?.摘要 || '—'}</p>
            <button type="button" disabled={busy} onClick={runSim}>
              重新执行激励校核
            </button>
          </section>
        )}

        {page === '合成立检' && (
          <section className="panel">
            <h2>合成立检</h2>
            <p className="muted">综合后检查是否推断锁存，并核对耗时门槛。</p>
            <table>
              <thead>
                <tr>
                  <th>门槛</th>
                  <th>结果</th>
                  <th>说明</th>
                </tr>
              </thead>
              <tbody>
                {Object.entries(limits || {}).map(([name, g]) => (
                  <tr key={name}>
                    <td>{name}</td>
                    <td>
                      <Badge ok={!!g.通过} text={g.通过 ? '过' : '未过'} />
                    </td>
                    <td>{g.说明}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            {(!limits || Object.keys(limits).length === 0) && (
              <p className="muted">尚未取得门槛，请先仿真或综合。</p>
            )}
            <button type="button" disabled={busy} onClick={runSynth}>
              运行合成立检
            </button>
          </section>
        )}

        {page === '工况表' && (
          <section className="panel">
            <h2>工况表</h2>
            <p className="muted">逐条或整批核对；结果以表格列出，不展示原始结构数据。</p>
            <div style={{ marginBottom: '0.75rem' }}>
              <button type="button" disabled={busy} onClick={runAllCases}>
                整批跑工况
              </button>
            </div>
            <table>
              <thead>
                <tr>
                  <th>编号</th>
                  <th>标题</th>
                  <th>期望</th>
                  <th>操作</th>
                  <th>最近结果</th>
                </tr>
              </thead>
              <tbody>
                {cases.map((c) => {
                  const hit = caseRows.find((x) => x.编号 === c.编号)
                  return (
                    <tr key={c.编号}>
                      <td>{c.编号}</td>
                      <td>
                        {c.标题}
                        <div className="muted">{c.说明}</div>
                      </td>
                      <td>{c.期望}</td>
                      <td>
                        <button type="button" className="secondary" disabled={busy} onClick={() => runCase(c.编号)}>
                          跑本条
                        </button>
                      </td>
                      <td>
                        {hit ? (
                          <Badge ok={!!hit.核对通过} text={hit.核对通过 ? '通过' : '未过'} />
                        ) : (
                          '—'
                        )}
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </section>
        )}

        {page === '收工札' && (
          <section className="panel">
            <h2>收工札</h2>
            <p className="muted">纯文本摘要，便于核对与录屏；不含原始结构数据堆砌。</p>
            <button type="button" disabled={busy} onClick={doExport}>
              重新导出
            </button>
            <div className="export-box" style={{ marginTop: '0.75rem' }}>
              {exportText || '尚未导出。点击「导出收工札」。'}
            </div>
          </section>
        )}
      </div>
    </div>
  )
}
