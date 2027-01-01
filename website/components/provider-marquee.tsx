import type { CSSProperties } from "react";
import { getProviders, type Provider } from "@/lib/providers";
import { external } from "@/lib/utils";

/** GitHub's anchor for a heading: "Grok Build" is grok-build, "Z.ai" is zai. */
const anchor = (name: string) => name.toLowerCase().replace(/[^\w\- ]/g, "").replace(/ /g, "-");

function ProviderList({ providers, docs, copy = false }: { providers: Provider[]; docs: string; copy?: boolean }) {
  return (
    <ul className="provider-list" aria-hidden={copy || undefined}>
      {providers.map(({ id, name, viewBox, paths }) => (
        <li key={id}>
          <a className="provider" href={`${docs}#${anchor(name)}`} title={`Read about ${name} support`}
            tabIndex={copy ? -1 : undefined} {...external}>
            <svg viewBox={viewBox} fill="currentColor" aria-hidden="true">
              {paths.map(({ d, evenOdd, transform }) => (
                <path key={d} d={d} fillRule={evenOdd ? "evenodd" : undefined} transform={transform} />
              ))}
            </svg>
            {name}
          </a>
        </li>
      ))}
    </ul>
  );
}

export async function ProviderMarquee() {
  const { providers, docs } = await getProviders();
  return (
    <section id="providers" className="providers" aria-label={`${providers.length} supported providers`}
      style={{ "--count": providers.length } as CSSProperties}>
      <div className="provider-track">
        {/* A copy fills the loop. It leads because the animation starts near its end. */}
        <ProviderList providers={providers} docs={docs} copy />
        <ProviderList providers={providers} docs={docs} />
      </div>
    </section>
  );
}
