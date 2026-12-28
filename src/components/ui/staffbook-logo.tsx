export default function StaffBookLogo({ compact = false }: { compact?: boolean }) {
  return (
    <div className={compact ? "flex items-center gap-2" : "flex items-center justify-center gap-3"}>
      <svg aria-hidden="true" viewBox="0 0 40 40" className={compact ? "size-9" : "size-11"}>
        <rect width="40" height="40" rx="12" fill="#ff907f" />
        <g fill="none" stroke="#50211e" strokeLinecap="round" strokeWidth="2">
          <rect x="11" y="9" width="19" height="23" rx="3" />
          <path d="M9 15h4m-4 6h4m-4 6h4m4-7 3 3 6-6" />
        </g>
      </svg>
      <span className={compact ? "text-lg font-bold tracking-tight sm:text-xl" : "text-3xl font-bold tracking-tight"}>StaffBook</span>
    </div>
  );
}
