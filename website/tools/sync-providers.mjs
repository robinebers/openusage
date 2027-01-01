// Copies the app's providers and their marks into lib/app-providers.json.
// `node tools/sync-providers.mjs` rewrites the file; `--check` fails when it is out of date.
import { readFileSync, writeFileSync } from "node:fs";
import { PROVIDER_KINDS_PATH, parseProviderKinds } from "../lib/provider-kinds.mjs";

const root = new URL("../../", import.meta.url);
const output = new URL("../lib/app-providers.json", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");

const providers = parseProviderKinds(read(PROVIDER_KINDS_PATH)).map(({ id, name }) => ({
  id,
  name,
  ...readMark(`Sources/OpenUsage/Resources/ProviderIcons/${id}.svg`),
}));
const json = JSON.stringify(providers, null, 2) + "\n";

if (process.argv.includes("--check")) {
  if (readFileSync(output, "utf8") !== json) {
    console.error(`website/lib/app-providers.json is out of date. Run \`node website/tools/sync-providers.mjs\`.`);
    process.exit(1);
  }
} else {
  writeFileSync(output, json);
}

/** The paths of a mark and a square viewBox fitted around what they draw, as the app does. */
function readMark(file) {
  const svg = read(file);
  const fail = (what) => { throw new Error(`${file}: unsupported ${what}`); };
  const paths = [];
  const box = { left: Infinity, top: Infinity, right: -Infinity, bottom: -Infinity };

  for (const [, tag, attributes] of svg.matchAll(/<([a-zA-Z]+)([^>]*)>/g)) {
    const attrs = Object.fromEntries([...attributes.matchAll(/([\w:-]+)="([^"]*)"/g)].map(([, k, v]) => [k, v]));
    const known = tag === "svg" ? ["width", "height", "viewBox", "fill", "xmlns"]
      : tag === "path" ? ["d", "fill", "fill-rule", "clip-rule", "transform"] : fail(`<${tag}>`);
    for (const key of Object.keys(attrs)) if (!known.includes(key)) fail(`${key} on <${tag}>`);
    if (tag === "svg") continue;

    let [dx, dy] = [0, 0];
    if (attrs.transform) {
      const move = attrs.transform.match(/^translate\(\s*([-\d.]+)[\s,]+([-\d.]+)\s*\)$/) ?? fail(attrs.transform);
      [dx, dy] = [Number(move[1]), Number(move[2])];
    }
    walkPath(attrs.d, fail, (x, y) => {
      box.left = Math.min(box.left, x + dx);
      box.right = Math.max(box.right, x + dx);
      box.top = Math.min(box.top, y + dy);
      box.bottom = Math.max(box.bottom, y + dy);
    });
    paths.push({
      d: attrs.d,
      ...(attrs["fill-rule"] === "evenodd" && { evenOdd: true }),
      ...(attrs.transform && { transform: attrs.transform }),
    });
  }
  if (paths.length === 0) fail("empty mark");

  // Wide and tall marks get a little more length than square ones, so all look about the same size.
  const width = box.right - box.left;
  const height = box.bottom - box.top;
  const side = Math.max(Math.max(width, height) * 1.04, Math.sqrt(width * height) * 1.2);
  const viewBox = [box.left + (width - side) / 2, box.top + (height - side) / 2, side, side]
    .map((n) => Number(n.toFixed(2))).join(" ");
  return { viewBox, paths };
}

/** Calls `visit` with points along an SVG path. */
function walkPath(d, fail, visit) {
  const tokens = d.match(/[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?/g);
  const arity = { M: 2, L: 2, H: 1, V: 1, C: 6, S: 4, Q: 4, T: 2, Z: 0 };
  let i = 0, command, x = 0, y = 0, startX = 0, startY = 0, cx = 0, cy = 0, previous = "";

  const curve = (...p) => {
    for (let step = 1; step <= 24; step++) {
      const t = step / 24;
      let q = p;
      while (q.length > 2) q = q.slice(2).map((v, k) => q[k] + (v - q[k]) * t);
      visit(q[0], q[1]);
    }
  };

  while (i < tokens.length) {
    if (/[a-zA-Z]/.test(tokens[i])) command = tokens[i++];
    const type = command?.toUpperCase();
    if (!(type in arity)) fail(`path command ${command}`);
    const relative = command !== type;
    const n = tokens.slice(i, i + arity[type]).map(Number);
    i += arity[type];
    const px = (k) => n[k] + (relative ? x : 0);
    const py = (k) => n[k] + (relative ? y : 0);
    const reflect = (types) => (types.includes(previous) ? [2 * x - cx, 2 * y - cy] : [x, y]);

    let [nx, ny] = [x, y];
    if (type === "M" || type === "L") {
      [nx, ny] = [px(0), py(1)];
      if (type === "M") { [startX, startY] = [nx, ny]; command = relative ? "l" : "L"; }
    } else if (type === "H") nx = px(0);
    else if (type === "V") ny = py(0);
    else if (type === "Z") [nx, ny] = [startX, startY];
    else if (type === "C" || type === "S") {
      const [ax, ay] = type === "C" ? [px(0), py(1)] : reflect("CS");
      const o = type === "C" ? 2 : 0;
      [cx, cy, nx, ny] = [px(o), py(o + 1), px(o + 2), py(o + 3)];
      curve(x, y, ax, ay, cx, cy, nx, ny);
    } else {
      [cx, cy] = type === "Q" ? [px(0), py(1)] : reflect("QT");
      const o = type === "Q" ? 2 : 0;
      [nx, ny] = [px(o), py(o + 1)];
      curve(x, y, cx, cy, nx, ny);
    }
    visit(nx, ny);
    [x, y, previous] = [nx, ny, type];
    if (type === "Z" && i < tokens.length && !/[a-zA-Z]/.test(tokens[i])) fail("number after Z");
  }
}
