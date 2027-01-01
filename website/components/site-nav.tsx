"use client";

import { useEffect, useRef, useState } from "react";
import { Moon, Sun } from "lucide-react";
import { AppLogo, GitHubMark } from "@/components/brand";
import { AppPreview } from "@/components/preview/app-preview";
import { TrackedLink } from "@/components/tracked-link";
import { REPO_URL } from "@/lib/github";
import { external } from "@/lib/utils";

export function SiteNav({ betaVersion }: { betaVersion: string | null }) {
  const header = useRef<HTMLElement>(null);
  const [open, setOpen] = useState<boolean>();

  useEffect(() => {
    // Pin the demo on desktop. On small screens it opens from the readings.
    const compact = window.matchMedia("(max-width: 960px)");
    function changeLayout() {
      setOpen(!compact.matches);
    }
    function dismiss(event: PointerEvent) {
      if (compact.matches && !header.current?.contains(event.target as Node)) setOpen(false);
    }
    changeLayout();
    compact.addEventListener("change", changeLayout);
    document.addEventListener("pointerdown", dismiss);
    return () => {
      compact.removeEventListener("change", changeLayout);
      document.removeEventListener("pointerdown", dismiss);
    };
  }, []);

  return (
    <header ref={header} className="site-nav" data-preview={open}>
      <a href="#home" aria-label="OpenUsage home"><AppLogo /></a>
      <TrackedLink event="nav_github_clicked" aria-label="OpenUsage on GitHub"
        href={REPO_URL} {...external} className="github-button">
        <GitHubMark size={16} /><span>GitHub</span>
      </TrackedLink>
      <label className="theme-switch" title="Switch appearance">
        <input id="daylight" type="checkbox" role="switch" aria-label="Light mode" />
        <Sun size={18} />
        <Moon size={17} />
      </label>
      <AppPreview betaVersion={betaVersion} open={open ?? true} onOpenChange={setOpen} />
    </header>
  );
}
