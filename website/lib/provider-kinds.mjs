/** Where the app declares its providers, relative to the repository root. */
export const PROVIDER_KINDS_PATH = "Sources/OpenUsage/Models/Account.swift";

/**
 * Reads the providers, in the app's order, from the source of `ProviderKind`.
 * @param {string} source
 * @returns {{ id: string, name: string }[]}
 */
export function parseProviderKinds(source) {
  const body = source.match(/enum ProviderKind\b[^{]*\{([\s\S]*?)var displayName\b[^{]*\{([\s\S]*?)\n {4}\}/);
  if (!body) throw new Error(`No ProviderKind enum with a displayName in ${PROVIDER_KINDS_PATH}`);
  const [, cases, names] = body;

  const displayNames = new Map(
    [...names.matchAll(/^\s*case \.(\w+): "([^"]+)"\s*$/gm)].map(([, kind, name]) => [kind, name]),
  );
  const kinds = [...cases.matchAll(/^\s*case (.+)$/gm)].map(([, declaration]) => {
    const match = declaration.match(/^(\w+)(?: = "([^"]+)")?\s*$/);
    const name = match && displayNames.get(match[1]);
    if (!match || !name) throw new Error(`Can't read ProviderKind case "${declaration}" in ${PROVIDER_KINDS_PATH}`);
    return { id: match[2] ?? match[1], name };
  });
  if (kinds.length === 0 || kinds.length !== displayNames.size) {
    throw new Error(`ProviderKind cases and display names differ in ${PROVIDER_KINDS_PATH}`);
  }
  return kinds;
}
