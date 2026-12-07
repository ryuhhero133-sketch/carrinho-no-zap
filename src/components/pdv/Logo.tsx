export function Logo({ size = 48 }: { size?: number }) {
  return (
    <svg width={size} height={size * 1.15} viewBox="0 0 100 115" aria-label="Logo E&B">
      <defs>
        <linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#FFD77C" /><stop offset="1" stopColor="#B07F2E" /></linearGradient>
      </defs>
      <rect x="38" y="4" width="24" height="14" rx="3" fill="url(#g)" />
      <rect x="44" y="18" width="12" height="8" fill="url(#g)" />
      <path d="M20 40 Q20 28 34 28 H66 Q80 28 80 40 V96 Q80 110 66 110 H34 Q20 110 20 96 Z" fill="none" stroke="url(#g)" strokeWidth="4" />
      <text x="50" y="80" textAnchor="middle" fontFamily="Cinzel, serif" fontWeight="700" fontSize="30" fill="url(#g)">E&amp;B</text>
    </svg>
  );
}
