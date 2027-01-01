"use client";

import { useState } from "react";
import { ArrowUpRight, Bell, ChevronRight, EyeOff, Gauge, Terminal, Users } from "lucide-react";
import { ApiExample } from "@/components/api-example";
import { AppIcon } from "@/components/brand";
import { REPO_URL } from "@/lib/github";
import { ClaudeIcon, CodexIcon, OpenUsageIcon } from "@/lib/icons";
import { external } from "@/lib/utils";

const slides = [
  {
    title: "Usage alerts",
    Icon: Bell,
    text: "Get alerts at 30% and 10% left. Set your own thresholds or get an early warning based on your pace.",
  },
  {
    title: "Priority view",
    Icon: Gauge,
    text: "See which plans are running low and which have room to spare before they reset.",
  },
  {
    title: "Multiple accounts",
    Icon: Users,
    text: "Compare work and personal plans side by side, or group multiple Claude or ChatGPT accounts together.",
  },
  {
    title: "Privacy mode",
    Icon: EyeOff,
    text: "Hide menu bar readings and blur account names while you share your screen.",
  },
  {
    title: "Command line",
    Icon: Terminal,
    text: "Read your usage as JSON in a script or add it to your terminal’s status line.",
    docs: `${REPO_URL}/blob/main/docs/cli.md`,
  },
];

function FeatureExample({ index }: { index: number }) {
  if (index === 0) {
    return (
      <div className="notification">
        <AppIcon size={52} />
        <div>
          <strong>Claude · Session</strong>
          <p>Only 10% left. Resets in 1h 32m.</p>
        </div>
        <span>now</span>
      </div>
    );
  }
  if (index === 3) {
    return (
      <div className="private-strip">
        <OpenUsageIcon width={19} height={19} /><span>9:41 AM</span>
      </div>
    );
  }
  const priority = index === 1;
  return (
    <div className="mini-list">
      <strong>{priority ? "Running Out" : "Claude"}</strong>
      <div>
        {priority ? <CodexIcon /> : <ClaudeIcon />}
        {priority ? "Session" : "Personal"}
        <span>{priority ? "9% left" : "Max 20x"}</span>
      </div>
      <div>
        <ClaudeIcon />
        {priority ? "Weekly" : "Work"}
        <span>{priority ? "24% left" : "Team"}</span>
      </div>
    </div>
  );
}

export function FeatureTour() {
  const [selected, select] = useState(0);
  return (
    <section id="features" className="shell feature-tour" aria-labelledby="tour-title">
      <div>
        <h2 className="section-title" id="tour-title">Know before<br />you run out</h2>
        <div className="tour-options">
          {slides.map(({ title, Icon, text, docs }, i) => (
            <div key={title} id={docs ? "cli" : undefined}>
              <h3>
                <button type="button" aria-expanded={i === selected}
                  aria-controls={`feature-${i}`} aria-disabled={i === selected}
                  onClick={() => select(i)}>
                  <Icon size={20} />{title}<ChevronRight size={16} />
                </button>
              </h3>
              <p className="body-copy" id={`feature-${i}`} hidden={i !== selected}>
                {text}
                {docs && <a className="text-link" href={docs} {...external}>Read the CLI docs <ArrowUpRight size={15} /></a>}
              </p>
            </div>
          ))}
        </div>
      </div>
      <div className="tour-scene">
        {slides[selected].docs ? <ApiExample /> : (
          <div key={selected} className="tour-overlay" aria-hidden="true"><FeatureExample index={selected} /></div>
        )}
      </div>
    </section>
  );
}
