import ThemeToggle from "@/components/theme/theme-toggle";
import StaffBookLogo from "@/components/ui/staffbook-logo";
import BranchSelector from "./branch-selector";
import OwnerMenu from "./owner-menu";

export default function AppHeader() {
  return (
    <header className="grid min-h-20 grid-cols-[minmax(0,1fr)_auto] items-center justify-between gap-3 border-b border-divider bg-surface px-3 py-3 sm:px-6 lg:flex lg:flex-wrap lg:px-8">
      <div className="justify-self-start lg:hidden">
        <StaffBookLogo compact />
      </div>
      <span className="hidden text-lg font-semibold tracking-tight lg:block">
        Market N Basket Mart
      </span>
      <div className="order-last col-span-2 w-full lg:order-none lg:ml-auto lg:w-auto">
        <BranchSelector />
      </div>
      <div className="flex items-center gap-2">
        <ThemeToggle compact />
        <OwnerMenu />
      </div>
    </header>
  );
}
