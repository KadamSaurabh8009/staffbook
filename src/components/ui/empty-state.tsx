import type { ReactNode } from "react";

type EmptyStateProps = {
  icon?: ReactNode;
  title: string;
  description: string;
  action?: ReactNode;
};

export default function EmptyState({ icon, title, description, action }: EmptyStateProps) {
  return (
    <section className="flex flex-col items-center rounded-2xl border border-divider bg-surface px-5 py-10 text-center sm:py-14">
      {icon && (
        <div aria-hidden="true" className="mb-4 rounded-xl bg-primary/20 p-3 text-foreground">
          {icon}
        </div>
      )}
      <h2 className="text-lg font-semibold tracking-tight text-foreground">{title}</h2>
      <p className="mt-2 max-w-prose text-sm leading-6 text-muted sm:text-base">{description}</p>
      {action && <div className="mt-5">{action}</div>}
    </section>
  );
}
