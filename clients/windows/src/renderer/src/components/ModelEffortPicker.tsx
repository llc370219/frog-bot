import React, { useMemo, useState } from 'react'
import { Check, Search } from 'lucide-react'
import type { AgyModelOption } from '@shared/types'
import { EFFORT_LABELS, groupModelsIntoFamilies, type CodingEffortLevel } from '../core/format'

export function ModelEffortPicker({
  agentId,
  models,
  currentModel,
  currentEffort,
  onApply,
  onCancel
}: {
  agentId: string
  models: AgyModelOption[]
  currentModel: string
  currentEffort: string
  onApply: (model: string, effort: string) => void
  onCancel: () => void
}) {
  const families = useMemo(() => groupModelsIntoFamilies(agentId, models), [agentId, models])
  const [search, setSearch] = useState('')

  // Resolve initial selected family & effort
  const initial = useMemo(() => {
    if (!currentModel) return { family: '', effort: (currentEffort || '') as CodingEffortLevel | '' }
    for (const fam of families) {
      if (fam.baseId === currentModel) {
        return { family: fam.baseId, effort: (currentEffort || '') as CodingEffortLevel | '' }
      }
      for (const [eff, mid] of Object.entries(fam.effortModelIDs)) {
        if (mid === currentModel) {
          return { family: fam.baseId, effort: eff as CodingEffortLevel }
        }
      }
    }
    return { family: currentModel, effort: (currentEffort || '') as CodingEffortLevel | '' }
  }, [currentEffort, currentModel, families])

  const [selectedFamily, setSelectedFamily] = useState(initial.family)
  const [selectedEffort, setSelectedEffort] = useState<CodingEffortLevel | ''>(initial.effort)

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase()
    if (!q) return families
    return families.filter(
      (f) => f.displayName.toLowerCase().includes(q) || f.baseId.toLowerCase().includes(q)
    )
  }, [families, search])

  const activeFam = families.find((f) => f.baseId === selectedFamily)
  const efforts = activeFam?.efforts ?? []

  const effortIdx = efforts.length > 0 ? Math.max(0, efforts.indexOf((selectedEffort || efforts[Math.floor(efforts.length / 2)]) as CodingEffortLevel)) : -1
  const effectiveEffort: CodingEffortLevel | '' =
    efforts.length > 0 ? (efforts[effortIdx] ?? efforts[0]) : ''

  const handleApply = () => {
    if (!selectedFamily) {
      onApply('', '')
      return
    }
    if (activeFam && effectiveEffort && activeFam.effortModelIDs[effectiveEffort]) {
      onApply(activeFam.effortModelIDs[effectiveEffort]!, effectiveEffort)
    } else {
      onApply(selectedFamily, effectiveEffort)
    }
  }

  return (
    <div style={{ width: 316, padding: 12, display: 'flex', flexDirection: 'column', gap: 10 }}>
      <div className="search-box">
        <Search size={13} />
        <input
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          placeholder="搜索模型…"
          autoFocus
        />
      </div>

      <div style={{ maxHeight: 210, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 2 }}>
        <button
          type="button"
          className="menu-item"
          style={{ background: selectedFamily === '' ? 'var(--s3)' : undefined }}
          onClick={() => {
            setSelectedFamily('')
            setSelectedEffort('')
          }}
        >
          <span style={{ flex: 1 }}>默认模型</span>
          {selectedFamily === '' ? <Check size={14} /> : null}
        </button>

        {filtered.map((fam) => {
          const isSel = selectedFamily === fam.baseId
          return (
            <button
              key={fam.baseId}
              type="button"
              className="menu-item"
              style={{ background: isSel ? 'var(--s3)' : undefined }}
              onClick={() => {
                setSelectedFamily(fam.baseId)
                if (fam.efforts.length > 0) {
                  setSelectedEffort(
                    fam.efforts.includes('medium') ? 'medium' : fam.efforts[0]
                  )
                } else {
                  setSelectedEffort('')
                }
              }}
            >
              <div style={{ flex: 1, minWidth: 0 }}>
                <div style={{ fontWeight: 500, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {fam.displayName}
                </div>
                {fam.displayName !== fam.baseId ? (
                  <div className="mono" style={{ fontSize: 11, color: 'var(--fg4)', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                    {fam.baseId}
                  </div>
                ) : null}
              </div>
              {isSel ? <Check size={14} /> : null}
            </button>
          )
        })}
        {filtered.length === 0 ? (
          <div style={{ padding: 14, textAlign: 'center', color: 'var(--fg4)', fontSize: 12 }}>无匹配模型</div>
        ) : null}
      </div>

      {efforts.length > 0 ? (
        <div
          style={{
            borderTop: '1px solid var(--line)',
            paddingTop: 10,
            display: 'flex',
            flexDirection: 'column',
            gap: 8
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', fontSize: 12 }}>
            <span style={{ color: 'var(--fg3)' }}>思考强度 (Effort)</span>
            {effectiveEffort ? (
              <span
                className="chip"
                style={{
                  background: `color-mix(in srgb, ${EFFORT_LABELS[effectiveEffort].color} 18%, transparent)`,
                  color: EFFORT_LABELS[effectiveEffort].color,
                  borderColor: 'transparent',
                  fontWeight: 600
                }}
              >
                {EFFORT_LABELS[effectiveEffort].short}
              </span>
            ) : null}
          </div>

          <div style={{ position: 'relative', padding: '4px 0' }}>
            <div className="effort-track" />
            <input
              type="range"
              min={0}
              max={Math.max(0, efforts.length - 1)}
              step={1}
              value={effortIdx}
              onChange={(e) => setSelectedEffort(efforts[Number(e.target.value)] ?? efforts[0])}
              style={{
                position: 'absolute',
                inset: 0,
                width: '100%',
                opacity: 0,
                cursor: 'pointer'
              }}
            />
            <div
              style={{
                position: 'absolute',
                top: 0,
                left: efforts.length > 1 ? `calc(${(effortIdx / (efforts.length - 1)) * 100}% - 7px)` : '0%',
                width: 14,
                height: 14,
                borderRadius: 99,
                background: '#fff',
                border: `2px solid ${effectiveEffort ? EFFORT_LABELS[effectiveEffort].color : 'var(--accent)'}`,
                boxShadow: '0 1px 4px var(--shadow)',
                pointerEvents: 'none'
              }}
            />
          </div>

          <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 11, color: 'var(--fg4)' }}>
            {efforts.map((ef) => (
              <button
                key={ef}
                type="button"
                onClick={() => setSelectedEffort(ef)}
                style={{
                  border: 0,
                  background: 'transparent',
                  padding: 0,
                  fontSize: 11,
                  color: ef === effectiveEffort ? 'var(--fg)' : 'var(--fg4)',
                  fontWeight: ef === effectiveEffort ? 600 : 400
                }}
              >
                {EFFORT_LABELS[ef].short}
              </button>
            ))}
          </div>

          {effectiveEffort ? (
            <div style={{ fontSize: 11.5, color: 'var(--fg3)' }}>{EFFORT_LABELS[effectiveEffort].desc}</div>
          ) : null}
        </div>
      ) : null}

      <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 6, borderTop: '1px solid var(--line)', paddingTop: 10 }}>
        <button type="button" className="pill-btn quiet" onClick={onCancel}>
          取消
        </button>
        <button type="button" className="pill-btn primary" onClick={handleApply}>
          应用
        </button>
      </div>
    </div>
  )
}
