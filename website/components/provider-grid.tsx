import { REPO_URL } from "@/lib/github";
import { plugins } from "@/lib/plugins";
import { external } from "@/lib/utils";

export function ProviderGrid({ version }: { version?: string }) {
  const docs = `${REPO_URL}/blob/${version ? `v${version}` : "main"}/docs/providers.md`;
  return (
    <section id="providers" className="shell providers" aria-label={`${plugins.length} supported providers`}>
      {plugins.map(({ id, name, Icon }) => {
        const anchor = name.toLowerCase().replace(" ", "-").replace(".", "");
        return (
          <a key={id} className={`provider provider-${id}`} href={`${docs}#${anchor}`}
            title={`Read about ${name} support`} {...external}>
            <Icon aria-hidden="true" />
            {name}
          </a>
        );
      })}
    </section>
  );
}
