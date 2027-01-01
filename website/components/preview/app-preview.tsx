"use client";

import { useEffect, useRef, useState } from "react";
import { Check, Copy, Settings } from "lucide-react";
import { ControlCenter, MenuBar } from "./menu-bar";
import { AllUsage, Priority, priorityGroups, type Display } from "./dashboard";
import { accounts as sample, percent, type Account } from "./readings";
import "./preview.css";

function CopySummary({ accounts, display }: { accounts: Account[]; display: Display }) {
  const [notice, setNotice] = useState("");
  async function copy() {
    const summary = priorityGroups(accounts).map(({ title, items }) => [
      title,
      ...items.map(({ account, row }) => {
        const amount = `${percent(row.left, display.used)}% ${display.used ? "used" : "left"}`;
        const reset = display.clock ? row.clock : `in ${row.reset}`;
        return `${account.name} · ${row.label} · ${amount} · resets ${reset}`;
      }),
    ].join("\n")).join("\n\n");
    try {
      await navigator.clipboard.writeText(summary);
      setNotice("Summary copied");
    } catch (error) {
      console.error("Could not copy the summary", error);
      setNotice("Clipboard unavailable");
    }
    setTimeout(() => setNotice(""), 1800);
  }

  return (
    <>
      <button type="button" className="mac-control" aria-label="Copy priority summary" onClick={copy}>
        <Copy size={14} />
      </button>
      {notice && <span className="mac-notice" role="status">{notice}</span>}
    </>
  );
}

interface PreviewProps {
  betaVersion: string | null;
  open: boolean;
  onOpenChange: (open: boolean) => void;
}

export function AppPreview({ betaVersion, open, onOpenChange }: PreviewProps) {
  const [accounts, setAccounts] = useState(sample);
  const [priority, setPriority] = useState(false);
  const [editing, setEditing] = useState(false);
  const [used, setUsed] = useState(false);
  const [clock, setClock] = useState(false);
  const [marks, setMarks] = useState(false);
  const [settings, setSettings] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const options = useRef<HTMLDivElement>(null);
  const refreshTimer = useRef<ReturnType<typeof setTimeout>>(undefined);

  useEffect(() => {
    if (!settings) return;
    function dismiss(e: PointerEvent) {
      if (!options.current?.contains(e.target as Node)) setSettings(false);
    }
    document.addEventListener("pointerdown", dismiss);
    return () => document.removeEventListener("pointerdown", dismiss);
  }, [settings]);

  useEffect(() => () => clearTimeout(refreshTimer.current), []);

  const display = {
    used, clock, marks,
    flipAmount: () => setUsed(!used),
    flipReset: () => setClock(!clock),
  };

  function refresh() {
    setRefreshing(true);
    refreshTimer.current = setTimeout(() => {
      setAccounts((current) => current.map((account) => ({
        ...account,
        readings: account.readings.map((row) => ({ ...row, left: Math.max(1, row.left - 1) })),
      })));
      setRefreshing(false);
    }, 650);
  }

  function resetPreview() {
    clearTimeout(refreshTimer.current);
    setRefreshing(false);
    setAccounts(sample);
    setPriority(false);
    setEditing(false);
    setUsed(false);
    setClock(false);
    setMarks(false);
    setSettings(false);
  }

  return (
    <div
      className="usage-preview"
      role="group"
      aria-label="Interactive preview of the OpenUsage beta with example accounts"
      onKeyDown={(e) => {
        if (e.key !== "Escape") return;
        if (settings) setSettings(false);
        else if (editing) setEditing(false);
        else onOpenChange(false);
      }}
    >
      <MenuBar accounts={accounts} used={used} open={open} toggle={() => onOpenChange(!open)} />
      <div id="preview-panel" className="mac-panel" hidden={!open}>
        <div className="mac-segments" role="group" aria-label="Dashboard">
          <button type="button" aria-pressed={priority} onClick={() => { setPriority(true); setEditing(false); }}>
            Priority
          </button>
          <button type="button" aria-pressed={!priority} onClick={() => setPriority(false)}>
            All Usage
          </button>
        </div>

        {priority ? (
          <Priority accounts={accounts} display={display} />
        ) : (
          <AllUsage accounts={accounts} setAccounts={setAccounts} editing={editing} display={display} />
        )}

        <div className="mac-footer">
          <div className="mac-version">
            <span>OpenUsage {betaVersion ?? "beta"}</span>
            <button type="button" onClick={refresh} disabled={refreshing} title="Refresh sample readings">
              {refreshing ? "Updating…" : "Next update in 5m"}
            </button>
          </div>
          {priority ? (
            <CopySummary accounts={accounts} display={display} />
          ) : (
            <button
              type="button"
              className="mac-control mac-customize"
              aria-pressed={editing}
              onClick={() => setEditing(!editing)}
            >
              {editing ? "Done" : <><ControlCenter />Customize</>}
            </button>
          )}
          <div className="mac-options" ref={options} onBlur={(e) => {
            if (e.relatedTarget && !e.currentTarget.contains(e.relatedTarget)) setSettings(false);
          }}>
            <button type="button" className="mac-control" aria-label="Preview settings"
              aria-expanded={settings} onClick={() => setSettings(!settings)}>
              <Settings size={16} strokeWidth={2.3} />
            </button>
            {settings && (
              <div className="mac-settings">
                {[
                  { title: "Show used", active: used, toggle: display.flipAmount },
                  { title: "Show reset times", active: clock, toggle: display.flipReset },
                  { title: "Pace marks", active: marks, toggle: () => setMarks(!marks) },
                ].map(({ title, active, toggle }) => (
                  <button type="button" key={title} aria-pressed={active} onClick={toggle}>
                    {title}{active && <Check size={14} />}
                  </button>
                ))}
                <hr />
                <button type="button" onClick={resetPreview}>Reset preview</button>
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
