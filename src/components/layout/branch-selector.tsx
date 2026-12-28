export default function BranchSelector() {
  return (
    <label className="flex min-h-11 items-center gap-3 rounded-xl border border-divider bg-background px-3 text-sm">
      <span className="font-medium">Branch</span>
      <select
        disabled
        aria-label="Branch"
        className="min-w-0 flex-1 cursor-not-allowed bg-transparent text-muted opacity-100 lg:flex-none"
      >
        <option>Not available yet</option>
      </select>
    </label>
  );
}
