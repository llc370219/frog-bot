import React, { useMemo, useState } from 'react'
import { Check, Copy } from 'lucide-react'

function CodeBlock({ lang, code, streaming = false }: { lang: string; code: string; streaming?: boolean }) {
  const [copied, setCopied] = useState(false)
  const cleanLang = (lang || '').trim().split(/\s+/)[0] || ''
  const isDiff = cleanLang.toLowerCase() === 'diff' || cleanLang.toLowerCase() === 'patch'

  const copy = () => {
    void navigator.clipboard.writeText(code)
    setCopied(true)
    setTimeout(() => setCopied(false), 1600)
  }

  return (
    <div className="code-block">
      <div className="code-block-head">
        <span className="mono">{cleanLang || 'text'}</span>
        <button type="button" className="pill-btn quiet compact" onClick={copy}>
          {copied ? <Check size={12} /> : <Copy size={12} />}
          {copied ? '已复制' : '复制'}
        </button>
      </div>
      <pre>
        {isDiff ? (
          <code style={{ display: 'block' }}>
            {code.split('\n').map((line, idx) => {
              const isAdd = line.startsWith('+') && !line.startsWith('+++')
              const isDel = line.startsWith('-') && !line.startsWith('---')
              const isHunk = line.startsWith('@@')
              return (
                <div
                  key={idx}
                  style={{
                    margin: '0 -14px',
                    padding: '0 14px',
                    background: isAdd
                      ? 'rgba(74, 222, 128, 0.1)'
                      : isDel
                        ? 'rgba(248, 113, 113, 0.1)'
                        : isHunk
                          ? 'rgba(96, 165, 250, 0.08)'
                          : 'transparent',
                    color: isAdd
                      ? 'var(--ok)'
                      : isDel
                        ? 'var(--danger)'
                        : isHunk
                          ? 'var(--unread)'
                          : 'var(--fg)'
                  }}
                >
                  {line || ' '}
                </div>
              )
            })}
            {streaming ? <span style={{ color: 'var(--fg2)', marginLeft: 2 }}>▍</span> : null}
          </code>
        ) : (
          <code>
            {code}
            {streaming ? <span style={{ color: 'var(--fg2)', marginLeft: 2 }}>▍</span> : null}
          </code>
        )}
      </pre>
    </div>
  )
}

function renderInline(text: string): React.ReactNode[] {
  const nodes: React.ReactNode[] = []
  // Match inline code, markdown links (http/https/file), bold (** / __), strikethrough, italic
  const regex =
    /(`[^`\n]+`)|(\[([^\]]+)\]\(((?:https?|file):\/\/[^\s)]+)\))|(\*\*([^*]+)\*\*)|(__([^_]+)__)|(~~([^~]+)~~)|(\*([^*\n]+)\*)/g
  let lastIdx = 0
  let match: RegExpExecArray | null
  let key = 0

  while ((match = regex.exec(text)) !== null) {
    if (match.index > lastIdx) {
      nodes.push(text.slice(lastIdx, match.index))
    }
    if (match[1]) {
      nodes.push(
        <code key={key++} className="inline-code">
          {match[1].slice(1, -1)}
        </code>
      )
    } else if (match[2]) {
      const label = match[3]
      const href = match[4]
      nodes.push(
        <a
          key={key++}
          href={href}
          title={href}
          onClick={(e) => {
            e.preventDefault()
            if (href.startsWith('file://')) {
              const rawPath = decodeURIComponent(href.replace(/^file:\/\/\/?/, ''))
              const localPath = /^[a-zA-Z]:/.test(rawPath)
                ? rawPath.replace(/\//g, '\\')
                : '/' + rawPath
              void window.frog.windowControls.showInFolder(localPath)
            } else {
              void window.frog.windowControls.openExternal(href)
            }
          }}
        >
          {label}
        </a>
      )
    } else if (match[5]) {
      nodes.push(<strong key={key++}>{match[6]}</strong>)
    } else if (match[7]) {
      nodes.push(<strong key={key++}>{match[8]}</strong>)
    } else if (match[9]) {
      nodes.push(<del key={key++}>{match[10]}</del>)
    } else if (match[11]) {
      nodes.push(<em key={key++}>{match[12]}</em>)
    }
    lastIdx = match.index + match[0].length
  }

  if (lastIdx < text.length) {
    nodes.push(text.slice(lastIdx))
  }
  return nodes
}

type MdSegment = { kind: 'code'; lang: string; content: string; unclosed?: boolean } | { kind: 'text'; content: string }

function splitFencedCode(raw: string): MdSegment[] {
  const segs: MdSegment[] = []
  const lines = raw.replace(/\r\n/g, '\n').split('\n')
  let inCode = false
  let fenceChar = ''
  let fenceLen = 3
  let lang = ''
  let buf: string[] = []

  for (const line of lines) {
    const openMatch = !inCode ? line.match(/^\s*(`{3,}|~{3,})([^\n]*)$/) : null
    if (openMatch) {
      if (buf.length > 0) {
        segs.push({ kind: 'text', content: buf.join('\n') })
        buf = []
      }
      inCode = true
      fenceChar = openMatch[1][0]
      fenceLen = openMatch[1].length
      lang = (openMatch[2] || '').trim()
      continue
    }

    if (inCode) {
      const closeRe = new RegExp(`^\\s*${fenceChar}{${fenceLen},}\\s*$`)
      if (closeRe.test(line)) {
        segs.push({ kind: 'code', lang, content: buf.join('\n') })
        buf = []
        inCode = false
        lang = ''
        continue
      }
    }
    buf.push(line)
  }

  if (buf.length > 0 || inCode) {
    segs.push(
      inCode
        ? { kind: 'code', lang, content: buf.join('\n'), unclosed: true }
        : { kind: 'text', content: buf.join('\n') }
    )
  }
  return segs
}

function isTableStart(lines: string[], idx: number): boolean {
  return idx + 1 < lines.length && lines[idx].includes('|') && /^\s*\|?[\s:-]+\|[\s|:-]*$/.test(lines[idx + 1])
}

function isHorizontalRule(line: string): boolean {
  return /^\s*(?:---+|\*\*\*+|___+)\s*$/.test(line)
}

function renderTextBlocks(text: string, streamingCursor = false): React.ReactNode {
  const lines = text.split('\n')
  const elements: React.ReactNode[] = []
  let i = 0
  let key = 0

  while (i < lines.length) {
    const line = lines[i]
    if (!line.trim()) {
      i++
      continue
    }

    // Horizontal rule
    if (isHorizontalRule(line)) {
      elements.push(<hr key={key++} className="md-hr" />)
      i++
      continue
    }

    // Heading (# .. ######)
    const heading = line.match(/^\s*(#{1,6})\s+(.+)$/)
    if (heading) {
      const level = heading[1].length
      const content = renderInline(heading[2])
      if (level === 1) elements.push(<h1 key={key++}>{content}</h1>)
      else if (level === 2) elements.push(<h2 key={key++}>{content}</h2>)
      else if (level === 3) elements.push(<h3 key={key++}>{content}</h3>)
      else elements.push(<h4 key={key++}>{content}</h4>)
      i++
      continue
    }

    // Blockquote
    if (/^\s*>/.test(line)) {
      const qLines: string[] = []
      while (i < lines.length && /^\s*>/.test(lines[i])) {
        qLines.push(lines[i].replace(/^\s*>\s?/, ''))
        i++
      }
      elements.push(
        <blockquote key={key++} style={{ whiteSpace: 'pre-wrap' }}>
          {renderInline(qLines.join('\n'))}
        </blockquote>
      )
      continue
    }

    // Unordered / Task list (preserving indentation depth)
    if (/^\s*[-*+]\s+/.test(line)) {
      const items: { indent: number; task?: boolean; text: string }[] = []
      while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) {
        const m = lines[i].match(/^(\s*)[-*+]\s+(.*)$/)!
        const indent = Math.min(4, Math.floor((m[1]?.length || 0) / 2))
        const body = m[2] || ''
        const taskM = body.match(/^\[( |x|X)\]\s+(.*)$/)
        if (taskM) {
          items.push({ indent, task: taskM[1].toLowerCase() === 'x', text: taskM[2] })
        } else {
          items.push({ indent, text: body })
        }
        i++
      }
      const isLast = i >= lines.length
      elements.push(
        <ul key={key++} className="md-list">
          {items.map((it, idx) => (
            <li
              key={idx}
              style={{
                marginLeft: it.indent * 18,
                listStyleType: it.task !== undefined ? 'none' : undefined
              }}
            >
              {it.task !== undefined ? (
                <span className={`md-task-box ${it.task ? 'is-done' : ''}`}>{it.task ? '✓' : ''}</span>
              ) : null}
              <span>{renderInline(it.text)}</span>
              {streamingCursor && isLast && idx === items.length - 1 ? (
                <span style={{ color: 'var(--fg2)', marginLeft: 2 }}>▍</span>
              ) : null}
            </li>
          ))}
        </ul>
      )
      continue
    }

    // Ordered list (preserving start number & indentation depth)
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: { indent: number; num: number; text: string }[] = []
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        const m = lines[i].match(/^(\s*)(\d+)\.\s+(.*)$/)!
        const indent = Math.min(4, Math.floor((m[1]?.length || 0) / 2))
        items.push({ indent, num: Number(m[2]) || 1, text: m[3] || '' })
        i++
      }
      const startNum = items[0]?.num ?? 1
      const isLast = i >= lines.length
      elements.push(
        <ol key={key++} start={startNum} className="md-list">
          {items.map((it, idx) => (
            <li key={idx} value={it.num} style={{ marginLeft: it.indent * 18 }}>
              {renderInline(it.text)}
              {streamingCursor && isLast && idx === items.length - 1 ? (
                <span style={{ color: 'var(--fg2)', marginLeft: 2 }}>▍</span>
              ) : null}
            </li>
          ))}
        </ol>
      )
      continue
    }

    // Markdown Table
    if (isTableStart(lines, i)) {
      const headerCells = line
        .split('|')
        .map((c) => c.trim())
        .filter((c, idx, arr) => !(idx === 0 && !c) && !(idx === arr.length - 1 && !c))
      i += 2
      const rows: string[][] = []
      while (i < lines.length && lines[i].includes('|') && lines[i].trim()) {
        const rowCells = lines[i]
          .split('|')
          .map((c) => c.trim())
          .filter((c, idx, arr) => !(idx === 0 && !c) && !(idx === arr.length - 1 && !c))
        rows.push(rowCells)
        i++
      }
      elements.push(
        <div key={key++} className="md-table-wrap">
          <table>
            <thead>
              <tr>
                {headerCells.map((c, idx) => (
                  <th key={idx}>{renderInline(c)}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.map((r, rIdx) => (
                <tr key={rIdx}>
                  {r.map((c, cIdx) => (
                    <td key={cIdx}>{renderInline(c)}</td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )
      continue
    }

    // Paragraph
    const pLines: string[] = []
    while (
      i < lines.length &&
      lines[i].trim() &&
      !isHorizontalRule(lines[i]) &&
      !isTableStart(lines, i) &&
      !/^\s*#{1,6}\s+/.test(lines[i]) &&
      !/^\s*>/.test(lines[i]) &&
      !/^\s*[-*+]\s+/.test(lines[i]) &&
      !/^\s*\d+\.\s+/.test(lines[i])
    ) {
      pLines.push(lines[i])
      i++
    }
    const isLast = i >= lines.length
    elements.push(
      <p key={key++} style={{ whiteSpace: 'pre-wrap' }}>
        {renderInline(pLines.join('\n'))}
        {streamingCursor && isLast ? <span style={{ color: 'var(--fg2)', marginLeft: 2 }}>▍</span> : null}
      </p>
    )
  }

  return elements
}

export function MarkdownView({
  text,
  streaming = false,
  fontSize = 14.5
}: {
  text: string
  streaming?: boolean
  fontSize?: number
}) {
  const segs = useMemo(() => splitFencedCode(text), [text])
  return (
    <div className="md-doc" style={{ fontSize }}>
      {segs.map((seg, idx) => {
        const isLast = idx === segs.length - 1
        if (seg.kind === 'code') {
          return <CodeBlock key={idx} lang={seg.lang} code={seg.content} streaming={streaming && isLast} />
        }
        return <React.Fragment key={idx}>{renderTextBlocks(seg.content, streaming && isLast)}</React.Fragment>
      })}
    </div>
  )
}

// Split plain conversational text into sentence bubbles like macOS Markdown.swift, preserving inline code
function splitIntoBubbles(text: string): string[] {
  const trimmed = text.trim()
  if (!trimmed) return []
  // Keep structured markdown (lists, headings, tables, hr) in a single bubble
  if (/^(#{1,6}\s|[-*+]\s|\d+\.\s|>|\||---+|\*\*\*+)/m.test(trimmed)) {
    return [trimmed]
  }
  const paragraphs = trimmed.split(/\n{2,}/).filter((p) => p.trim())
  const out: string[] = []
  for (const para of paragraphs) {
    let cur = ''
    let inBacktick = false
    for (let i = 0; i < para.length; i++) {
      const ch = para[i]
      if (ch === '`') inBacktick = !inBacktick
      cur += ch
      if (!inBacktick && (ch === '。' || ch === '！' || ch === '？' || ch === '\n')) {
        const cleaned = cur.trim()
        if (cleaned) out.push(cleaned)
        cur = ''
      }
    }
    if (cur.trim()) out.push(cur.trim())
  }
  // Cap bubble count so long essays don't explode into 30 tiny bubbles
  if (out.length > 6) return paragraphs
  return out
}

export function AssistantBubbles({ text, streaming = false }: { text: string; streaming?: boolean }) {
  const segs = useMemo(() => splitFencedCode(text), [text])

  const items: ({ kind: 'code'; lang: string; content: string } | { kind: 'bubble'; content: string })[] = []
  for (const seg of segs) {
    if (seg.kind === 'code') {
      items.push(seg)
    } else {
      const bubbles = splitIntoBubbles(seg.content)
      for (const b of bubbles) items.push({ kind: 'bubble', content: b })
    }
  }

  if (items.length === 0 && streaming) {
    return (
      <div className="msg-bot-bubble is-last">
        <span style={{ color: 'var(--fg2)' }}>▍</span>
      </div>
    )
  }

  return (
    <>
      {items.map((item, idx) => {
        const isLast = idx === items.length - 1
        if (item.kind === 'code') {
          return (
            <div key={idx} style={{ width: '100%', maxWidth: 680 }}>
              <CodeBlock lang={item.lang} code={item.content} streaming={streaming && isLast} />
            </div>
          )
        }
        return (
          <div key={idx} className={`msg-bot-bubble ${isLast ? 'is-last' : ''}`}>
            <MarkdownView text={item.content} streaming={streaming && isLast} fontSize={14.5} />
          </div>
        )
      })}
    </>
  )
}
