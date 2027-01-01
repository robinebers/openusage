import { Menu } from "lucide-react";
import { percent, severity, type Account, type Reading } from "./readings";

export interface Display {
  used: boolean;
  clock: boolean;
  marks: boolean;
  flipAmount: () => void;
  flipReset: () => void;
}

function Limit({ row, display }: { row: Reading; display: Display }) {
  const { used, clock, marks, flipAmount, flipReset } = display;
  const amount = percent(row.left, used);
  return (
    <div className="mac-row mac-limit" data-severity={severity(row.left)}>
      <span>{row.label}</span>
      <span className="mac-meter" title={`${row.left}% left · resets in ${row.reset}`}>
        <span style={{ width: `${amount}%` }} />
        {marks && <i style={{ left: `${percent(row.pace, used)}%` }} />}
      </span>
      <button type="button" onClick={flipAmount} title={used ? "Show remaining" : "Show used"}>
        {amount}%<span className="sr-only">{used ? " used" : " left"}</span>
      </button>
      <button type="button" onClick={flipReset} title={clock ? "Show countdown" : "Show reset time"}>
        {clock ? row.clock : row.reset}
      </button>
    </div>
  );
}

function move<T>(items: T[], from: number, to: number) {
  const next = [...items];
  next.splice(to < 0 ? items.length - 1 : to, 0, ...next.splice(from, 1));
  return next;
}

// A click cycles the item up one position, so the grips also work on touch and with a keyboard.
function Grip({ label, order, index, onMove }: {
  label: string; order: string; index: number; onMove: (from: number, to: number) => void;
}) {
  return (
    <button
      type="button"
      className="mac-grip"
      aria-label={`Move ${label} up`}
      title="Drag to reorder or click to move up"
      draggable
      onClick={() => onMove(index, index - 1)}
      onDragStart={(e) => e.dataTransfer.setData(order, String(index))}
      onDragOver={(e) => { if (e.dataTransfer.types.includes(order)) e.preventDefault(); }}
      onDrop={(e) => {
        e.preventDefault();
        const from = e.dataTransfer.getData(order);
        if (from) onMove(Number(from), index);
      }}
    >
      <Menu size={14} />
    </button>
  );
}

export function AllUsage({ accounts, setAccounts, editing, display }: {
  accounts: Account[];
  setAccounts: (accounts: Account[]) => void;
  editing: boolean;
  display: Display;
}) {
  function update(account: Account, readings: Reading[]) {
    setAccounts(accounts.map((item) => item === account ? { ...item, readings } : item));
  }

  return (
    <div className="mac-accounts" data-clock={display.clock}>
      {accounts.map((account, index) => {
        const { name, Icon, plan, label, readings } = account;
        return (
          <div key={name}>
            <div className="mac-account-heading">
              <strong>{name}</strong>
              <Icon aria-hidden="true" />
              {editing && (
                <Grip label={name} order="accounts" index={index}
                  onMove={(from, to) => setAccounts(move(accounts, from, to))} />
              )}
            </div>
            <div className="mac-card">
              <div className="mac-plan"><span>{label}</span><span>{plan}</span></div>
              {readings.map((row, i) => editing ? (
                <div key={row.label} className="mac-row">
                  <label>
                    <input type="checkbox" checked={row.shown} aria-label={`${name} ${row.label}`}
                      onChange={() => update(account, readings.map((r) => r === row ? { ...r, shown: !r.shown } : r))}
                    />
                    {row.label}
                  </label>
                  <Grip label={`${name} ${row.label}`} order={`readings-${index}`} index={i}
                    onMove={(from, to) => update(account, move(readings, from, to))} />
                </div>
              ) : <Limit key={row.label} row={row} display={display} />)}
            </div>
          </div>
        );
      })}
    </div>
  );
}

export function priorityGroups(accounts: Account[]) {
  const limits = accounts.flatMap((account) =>
    account.readings.map((row) => ({ account, row }))
  );
  return [
    { title: "Running Out", items: limits.filter(({ row }) => row.left <= 30).sort((a, b) => a.row.left - b.row.left) },
    { title: "Use It or Lose It", items: limits.filter(({ row }) => row.expiring && row.left > 50) },
  ].filter(({ items }) => items.length > 0);
}

export function Priority({ accounts, display }: { accounts: Account[]; display: Display }) {
  const { used, clock, flipAmount, flipReset } = display;
  return (
    <div className="mac-priority">
      {priorityGroups(accounts).map(({ title, items }) => (
        <div key={title}>
          <h3>{title}</h3>
          {items.map(({ account: { name, Icon, label }, row }) => {
            const amount = percent(row.left, used);
            return (
              <div key={name + row.label} className="mac-priority-row" data-severity={severity(row.left)}>
                <div className="mac-ring">
                  <svg viewBox="0 0 36 36" aria-hidden="true">
                    <circle cx="18" cy="18" r="16" pathLength="100" />
                    <circle cx="18" cy="18" r="16" pathLength="100" strokeDasharray={`${amount} 100`} />
                    {display.marks && (
                      <path d="M16 18h4" stroke="currentColor" strokeWidth="1.5"
                        transform={`rotate(${percent(row.pace, used) * 3.6} 18 18) translate(16)`} />
                    )}
                  </svg>
                  <Icon aria-label={name} />
                </div>
                <div>{row.label}<small>{label}</small></div>
                <div>
                  <button type="button" onClick={flipAmount}>{amount}% {used ? "used" : "left"}</button>
                  <button type="button" onClick={flipReset}>
                    {clock ? row.clock : row.expiring ? `Resets in ${row.reset}` : row.reset}
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      ))}
    </div>
  );
}
