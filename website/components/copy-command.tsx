"use client";

import { useState } from "react";
import { Check, Copy } from "lucide-react";
import { track } from "@vercel/analytics";

interface CopyCommandProps {
  command: string;
  event: string;
  label?: string;
}

export function CopyCommand({ command, event, label }: CopyCommandProps) {
  const [status, setStatus] = useState("");
  async function copy() {
    try {
      await navigator.clipboard.writeText(command);
      setStatus("Copied");
      track(event);
    } catch (error) {
      console.error("Could not copy the command", error);
      setStatus("Clipboard unavailable");
    }
    setTimeout(() => setStatus(""), 1800);
  }

  return (
    <button
      className="copy-command"
      type="button"
      aria-label={label ? `Copy ${label} command` : `Copy command: ${command}`}
      title={label ? command : undefined}
      onClick={copy}
    >
      {label ?? <><span aria-hidden="true">$</span><code>{command}</code></>}
      {status === "Copied" ? <Check size={15} /> : <Copy size={15} />}
      <span className="copy-status" role="status">{status}</span>
    </button>
  );
}
