import { cache } from "react";
import catalog from "./app-providers.json";
import { REPO, REPO_URL, getStableRelease } from "./github";
import { PROVIDER_KINDS_PATH, parseProviderKinds } from "./provider-kinds.mjs";

export interface Provider {
  id: string;
  name: string;
  viewBox: string;
  paths: { d: string; evenOdd?: boolean; transform?: string }[];
}

const bundled: Provider[] = catalog;

/** The providers of one release, read from that release's source. */
async function releasedProviders(version: string): Promise<Provider[]> {
  const res = await fetch(
    `https://raw.githubusercontent.com/${REPO}/v${version}/${PROVIDER_KINDS_PATH}`,
    { next: { revalidate: 86400 } },
  );
  if (!res.ok) throw new Error(`GitHub answered ${res.status} for the providers of v${version}`);
  const marks = new Map(bundled.map((provider) => [provider.id, provider]));
  return parseProviderKinds(await res.text()).flatMap(({ id, name }) => {
    const mark = marks.get(id);
    // A provider removed on `main` has no mark left to show.
    return mark ? [{ ...mark, name }] : [];
  });
}

/**
 * The providers in the latest stable release, which is what the download buttons offer. A provider
 * added on `main` appears here once it ships in a stable release.
 */
export const getProviders = cache(async () => {
  const stable = await getStableRelease();
  try {
    if (!stable) throw new Error("The latest stable release is unknown");
    return {
      providers: await releasedProviders(stable.version),
      docs: `${REPO_URL}/blob/v${stable.version}/docs/providers.md`,
    };
  } catch (error) {
    // Like the download links, fall back to `main` until GitHub answers again.
    console.error("Could not load the stable release's providers; showing all of them.", error);
    return { providers: bundled, docs: `${REPO_URL}/blob/main/docs/providers.md` };
  }
});

export function providerSummary(providers: Provider[]) {
  const named = ["claude", "codex", "cursor", "copilot"]
    .flatMap((id) => providers.filter((provider) => provider.id === id))
    .map((provider) => provider.name);
  return `${named.join(", ")} and ${providers.length - named.length} more`;
}
