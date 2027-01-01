import { HeroContent } from "@/components/hero-content";
import { SiteNav } from "@/components/site-nav";
import { ProviderGrid } from "@/components/provider-grid";
import { TrackedLink } from "@/components/tracked-link";
import { DownloadButtons } from "@/components/download-buttons";
import { FeatureTour } from "@/components/feature-tour";
import { Maintainers } from "@/components/maintainers";
import { AppIcon, AppLogo } from "@/components/brand";
import { external } from "@/lib/utils";
import { REPO_URL, RELEASES_URL, getBetaRelease, getContributors, getStableRelease } from "@/lib/github";
import "./desktop.css";
import "./lookout.css";
import "./sections.css";

const footerLinks = [
  { event: "footer_github_clicked", href: REPO_URL, label: "GitHub" },
  { event: "footer_youtube_clicked", href: "https://itsbyrob.in/youtube", label: "YouTube" },
  { event: "footer_twitter_clicked", href: "https://itsbyrob.in/x", label: "X" },
  { event: "footer_newsletter_clicked", href: "https://robinebers.com", label: "Newsletter" },
];

export default async function Home() {
  const [stable, beta, contributors] = await Promise.all([
    getStableRelease(), getBetaRelease(), getContributors(),
  ]);

  return (
    <>
      <main id="home">
        <div className="desktop">
          <SiteNav betaVersion={beta?.version ?? null} />
          <HeroContent stable={stable} />
        </div>
        <ProviderGrid version={stable?.version} />
        <FeatureTour />
        <Maintainers contributors={contributors} />
        <section className="closing" aria-labelledby="download">
          <AppIcon size={98} />
          <h2 id="download" className="section-title">Get OpenUsage for Mac</h2>
          <p>
            Free for macOS 15+ <span aria-hidden="true">·</span>{" "}
            <TrackedLink event="nav_changelog_clicked" href={stable?.url ?? RELEASES_URL} {...external}>
              {stable ? `v${stable.version} release notes` : "Release notes"}
            </TrackedLink>
          </p>
          <DownloadButtons stable={stable} beta={beta} />
        </section>
      </main>
      <footer className="shell footer">
        <a href="#home"><AppLogo /></a>
        <span>Made by <a href="https://robinebers.com" {...external}>Robin Ebers</a></span>
        <nav aria-label="More links">
          {footerLinks.map(({ label, event, href }) => (
            <TrackedLink key={label} event={event} href={href} {...external}>{label}</TrackedLink>
          ))}
        </nav>
      </footer>
    </>
  );
}
