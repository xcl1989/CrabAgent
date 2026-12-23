import type { ReactNode } from "react";
import "./management-header.css";

type Props = { title: ReactNode; icon?: ReactNode; children?: ReactNode; level?: 1 | 2; className?: string };

/** Shared management heading with responsive actions. */
export function ManagementHeader({ title, icon, children, level = 1, className = "" }: Props) {
  const Heading = level === 1 ? "h1" : "h2";
  return <header className={`management-header ${className}`}>
    <div className="management-header__identity">
      {icon && <span className="management-header__icon" aria-hidden="true">{icon}</span>}
      <Heading className="management-header__title">{title}</Heading>
    </div>
    {children && <div className="management-header__actions">{children}</div>}
  </header>;
}
