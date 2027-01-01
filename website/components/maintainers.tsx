import { ArrowUpRight } from "lucide-react";
import Image from "next/image";
import { TrackedLink } from "@/components/tracked-link";
import { GitHubMark } from "@/components/brand";
import { REPO_URL, type Contributor } from "@/lib/github";
import { external } from "@/lib/utils";

const maintainers = [
  { name: "Robin Ebers", avatar: "robinebers", github: "robinebers", x: "robinebers", website: "https://robinebers.com" },
  { name: "Mert Can Demir", avatar: "validatedev", github: "validatedev", x: "validatedev", website: "https://mertcandemir.dev" },
  { name: "David Arutyunyan", avatar: "waosdx", github: "davidarny", x: "waosdx" },
];

export function Maintainers({ contributors }: { contributors: Contributor[] }) {
  return (
    <section className="shell community" id="open-source" aria-labelledby="community-title">
      <div>
        <h2 className="section-title" id="community-title">Built for Mac.<br />Open source.</h2>
        <p className="body-copy">
          Written in Swift and SwiftUI. Released under the MIT license.
        </p>
        <div className="community-links">
          <TrackedLink className="text-link" event="view_on_github_clicked" href={REPO_URL} {...external}>
            <GitHubMark /> View on GitHub <ArrowUpRight size={16} />
          </TrackedLink>
          <a className="text-link" href={`${REPO_URL}/blob/main/docs/adding-a-provider.md`} {...external}>
            Add a provider <ArrowUpRight size={15} />
          </a>
        </div>
      </div>
      <div className="people">
        <h3>Maintainers</h3>
        {maintainers.map(({ name, avatar, github, website, x }) => (
          <div key={name} className="maintainer">
            <Image alt="" width={35} height={35} src={`/maintainers/${avatar}.webp`} />
            <strong>{name}</strong>
            <a aria-label={`${name} on GitHub`} href={`https://github.com/${github}`} {...external}>GitHub</a>
            <a aria-label={`${name} on X`} href={`https://x.com/${x}`} {...external}>X</a>
            {website && <a aria-label={`${name}’s website`} href={website} {...external}>Website</a>}
          </div>
        ))}
        {contributors.length > 0 && (
          <details className="contributors">
            <summary>
              <span>{contributors.length} contributors</span>
              <span aria-hidden="true">
                {contributors.slice(0, 6).map((c) => <Avatar key={c.login} person={c} />)}
              </span>
            </summary>
            <div>
              {contributors.map((c) => (
                <a key={c.login} title={c.login} href={c.html_url} {...external}>
                  <Avatar person={c} />
                </a>
              ))}
            </div>
          </details>
        )}
      </div>
    </section>
  );
}

function Avatar({ person }: { person: Contributor }) {
  // GitHub serves a size-specific, cached avatar.
  // eslint-disable-next-line @next/next/no-img-element
  return <img width={32} height={32} loading="lazy" src={`${person.avatar_url}&s=72`} alt={person.login} />;
}
