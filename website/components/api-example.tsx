import { CopyCommand } from "@/components/copy-command";

const command = "openusage codex | jq '.providers[].resources.session'";
const session = {
  kind: "consumption",
  unit: "percent",
  used: 91,
  limit: 100,
  remaining: 9,
  utilization: 0.91,
  resetsAt: "2026-11-03T10:23:00.000Z",
  windowSeconds: 18000,
};

export function ApiExample() {
  return (
    <div className="terminal">
      <div className="terminal-header"><i /><i /><i /><span>openusage — zsh</span></div>
      <CopyCommand command={command} event="cli_example_copied" />
      <pre><code>{"{\n"}{Object.entries(session).map(([key, val], index) => (
        <span key={key}>
          {"  "}<b>&quot;{key}&quot;</b>{": "}
          <span className={typeof val}>{JSON.stringify(val)}</span>
          {index < Object.keys(session).length - 1 ? ",\n" : "\n"}
        </span>
      ))}{"}"}</code></pre>
    </div>
  );
}
