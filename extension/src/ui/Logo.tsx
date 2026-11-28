/**
 * size: 图标边长(像素)
 */
interface LogoProps {
  size?: number
}

/** 品牌标:靛蓝渐变圆角方块里的一扇拱门,形状与 Android 启动图标一致 */
export default function Logo({ size = 40 }: LogoProps) {
  return (
    <svg className="logo" width={size} height={size} viewBox="0 0 48 48" aria-hidden="true" focusable="false">
      <defs>
        <linearGradient id="fg-logo-fill" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#6d65ff" />
          <stop offset="1" stopColor="#4338ca" />
        </linearGradient>
      </defs>
      <rect width="48" height="48" rx="14" fill="url(#fg-logo-fill)" />
      <g transform="translate(13 13) scale(0.4583) translate(-30 -30)" fill="#fff">
        <path d="M30,78 L30,50 C30,38 38,30 54,30 C70,30 78,38 78,50 L78,78 Z M38,78 L70,78 L70,51 C70,43 64,38 54,38 C44,38 38,43 38,51 Z" />
        <circle cx="63" cy="58" r="3" />
      </g>
    </svg>
  )
}
