import { ClaudeIcon, CodexIcon } from "@/lib/icons";

export type Reading = {
  label: string;
  shown: boolean;
  left: number;
  reset: string;
  clock: string;
  pace: number;
  expiring?: boolean;
};

export type Account = {
  name: string;
  Icon: typeof ClaudeIcon;
  label: string;
  plan: string;
  readings: Reading[];
};

// Example readings as of 9:41 AM. The dashboard, Priority and the strip share this data.
export const accounts: Account[] = [
  {
    name: "Claude", Icon: ClaudeIcon, label: "Personal", plan: "Max 20x",
    readings: [
      { label: "Session", shown: true, left: 72, reset: "1h 32m", clock: "11:13 AM", pace: 31 },
      { label: "Weekly", shown: false, left: 24, reset: "2d 4h", clock: "Thu 1:41 PM", pace: 31 },
    ],
  },
  {
    name: "ChatGPT", Icon: CodexIcon, label: "Work", plan: "Pro",
    readings: [
      { label: "Session", shown: true, left: 9, reset: "42m", clock: "10:23 AM", pace: 14 },
      { label: "Weekly", shown: false, left: 68, reset: "18h", clock: "Wed 3:41 AM", pace: 11, expiring: true },
    ],
  },
];

export function percent(left: number, used: boolean) {
  return used ? 100 - left : left;
}

export function severity(left: number) {
  return left <= 10 ? "critical" : left <= 30 ? "warning" : "normal";
}
