import { useEffect, useRef, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'

interface TipProps {
  text: string
  children: ReactNode
  /** Hover delay in ms (focus shows immediately). */
  delay?: number
}

interface TipPosition {
  left: number
  top: number
  below: boolean
}

const TIP_WIDTH = 280

/** Styled hover/focus popover replacing native title tooltips: instant on
 * focus, short-delayed on hover, viewport-clamped, Escape to dismiss. */
export function Tip({ text, children, delay = 120 }: TipProps) {
  const anchorRef = useRef<HTMLSpanElement>(null)
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const [pos, setPos] = useState<TipPosition | null>(null)

  const show = () => {
    const anchor = anchorRef.current
    if (!anchor) return
    const rect = anchor.getBoundingClientRect()
    const below = rect.top < 120
    setPos({
      left: Math.min(Math.max(rect.left + rect.width / 2 - TIP_WIDTH / 2, 8), window.innerWidth - TIP_WIDTH - 8),
      top: below ? rect.bottom + 8 : rect.top - 8,
      below,
    })
  }
  const scheduleShow = () => {
    if (timerRef.current) clearTimeout(timerRef.current)
    timerRef.current = setTimeout(show, delay)
  }
  const hide = () => {
    if (timerRef.current) clearTimeout(timerRef.current)
    timerRef.current = null
    setPos(null)
  }

  useEffect(() => {
    if (!pos) return
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') hide()
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [pos])

  useEffect(() => hide, [])

  return (
    <span
      ref={anchorRef}
      className="tip-anchor"
      onMouseEnter={scheduleShow}
      onMouseLeave={hide}
      onFocusCapture={show}
      onBlurCapture={hide}
    >
      {children}
      {pos &&
        createPortal(
          <div
            className="tip-pop"
            role="tooltip"
            style={{
              left: pos.left,
              top: pos.top,
              transform: pos.below ? undefined : 'translateY(-100%)',
            }}
          >
            {text}
          </div>,
          document.body,
        )}
    </span>
  )
}
