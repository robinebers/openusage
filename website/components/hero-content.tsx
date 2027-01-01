import Image from "next/image";
import { CopyCommand } from "@/components/copy-command";
import { MacDownload } from "@/components/download-buttons";
import type { Release } from "@/lib/github";

export function HeroContent({ stable }: { stable: Release | null }) {
  return (
    <section className="hero" aria-labelledby="headline">
      <div className="hero-copy">
        <h1 id="headline">Keep an eye<br />on <span>your AI</span></h1>
        <p>Track AI usage and reset times right in your Mac’s menu bar.</p>
        <div className="install-options">
          <MacDownload stable={stable} event="hero_download_clicked" />
          <CopyCommand command="brew install --cask openusage" event="hero_brew_copied" label="Homebrew" />
        </div>
        <div className="platform">
          <a href="#open-source">Free and open source</a>
          <span>macOS 15+</span>
        </div>
      </div>
      <div className="lookout">
        <Image
          src="/posters/lookout.webp"
          alt="A little vintage Mac in a red parka smiles above a pair of binoculars aimed at the menu bar."
          width={1312}
          height={1199}
          unoptimized
          preload
        />
        <span className="binoculars" aria-hidden="true" />
      </div>
    </section>
  );
}
