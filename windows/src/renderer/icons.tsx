import * as L from 'lucide-react'

/** Los símbolos SF de las teclas del Mac (keys.json) → iconos de Lucide, para que un keys.json valga en los dos. */
export const ICONS: Record<string, L.LucideIcon> = {
  'arrow.right.circle': L.CircleArrowRight, 'testtube.2': L.TestTube, 'wrench.and.screwdriver': L.Wrench, eye: L.Eye,
  'arrow.uturn.backward.circle': L.Undo2, 'stop.circle': L.CircleStop, 'arrow.up.circle.fill': L.CircleArrowUp,
  'arrow.down.circle.fill': L.CircleArrowDown, 'arrow.up.to.line': L.ArrowUpToLine, 'arrow.down.to.line': L.ArrowDownToLine,
  scope: L.Crosshair, 'arrow.left.arrow.right.circle.fill': L.ArrowLeftRight, 'xmark.circle.fill': L.CircleX,
  'trash.circle.fill': L.Trash2, 'bolt.circle.fill': L.Zap, 'bolt.horizontal.circle.fill': L.Bolt, sparkles: L.Sparkles,
  circle: L.Circle, 'paperplane': L.Send, 'checkmark.circle': L.Check, 'text.bubble': L.MessageSquare, 'lightbulb': L.Lightbulb,
  'ant': L.Bug, 'hand.raised': L.Hand, 'star': L.Star, 'play.circle': L.Play, 'pause.circle': L.Pause, 'rocket': L.Rocket,
  'chart.line.uptrend.xyaxis': L.TrendingUp, 'keyboard': L.Keyboard,
}
export function KeyIcon({ name, size = 16 }: { name: string; size?: number }) {
  const I = ICONS[name] ?? L.Circle
  return <I size={size} strokeWidth={1.8} />
}
