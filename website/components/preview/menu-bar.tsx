import { ChevronDown } from "lucide-react";
import { OpenUsageIcon } from "@/lib/icons";
import { percent, type Account } from "./readings";

export function ControlCenter() {
  return (
    <svg aria-hidden="true" viewBox="0 0 20 20" width="17" height="17" fill="currentColor">
      <rect x="2" y="2" width="16" height="6" rx="3" stroke="currentColor" strokeWidth="1.5" fill="none" />
      <circle cx="5.3" cy="5" r="2.1" />
      <path fillRule="evenodd" d="M5 11a3.5 3.5 0 0 0 0 7h10a3.5 3.5 0 1 0 0-7z M14.7 12.2a2.3 2.3 0 1 0 0 4.6 2.3 2.3 0 1 0 0-4.6" />
    </svg>
  );
}

interface MenuBarProps {
  accounts: Account[];
  used: boolean;
  open: boolean;
  toggle: () => void;
}

export function MenuBar({ accounts, used, open, toggle }: MenuBarProps) {
  const visible = accounts.filter((account) => account.readings.some((reading) => reading.shown));
  return (
    <div className="mac-strip">
      <button
        type="button"
        className="mac-trigger"
        onClick={toggle}
        aria-expanded={open}
        aria-controls="preview-panel"
        title={open ? "Close preview" : "Try OpenUsage"}
        aria-label={open ? "Close usage preview" : "Open usage preview"}
      >
        {visible.length === 0 && <OpenUsageIcon width={18} height={18} />}
        {visible.map(({ Icon, name, readings }) => (
          <span key={name} className="mac-reading">
            <Icon aria-label={name} />
            <span>
              {readings.filter((row) => row.shown).map((row) => (
                <span key={row.label}>
                  {percent(row.left, used)}%
                </span>
              ))}
            </span>
          </span>
        ))}
        <ChevronDown className="preview-caret" size={14} />
      </button>
      <span className="mac-status" aria-hidden="true">9:41 AM</span>
    </div>
  );
}
