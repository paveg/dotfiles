#!/usr/bin/env node
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, extname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { fileURLToPath } from "node:url";
import { CONTENT_TYPES, ORIGIN, launchChrome, lintDiagram, locateAsset, parseDiagram, readPalette, textFitWarnings } from "./lib.mjs";

const usage =
  "usage: excalidraw-render <file.excalidraw> [--output out.png] [--scale 2 | --png-width px] [--width 1920] [--svg out.svg] [--transparent] [--palette file|none] [--check]";

const help = `${usage}

Render an Excalidraw file to a PNG (and an SVG) offline, and check it. Prints the PNG's path.

Options:
  --output <png>     where the PNG goes (default: next to the input)
  --scale <n>        device pixels per unit (default 2)
  --png-width <px>   exact PNG width instead of --scale, for example twice the width a README shows
  --width <px>       widest drawing the page fits (default 1920)
  --svg <svg>        also write the SVG, at the diagram's own size, fonts embedded
  --transparent      no background in the SVG or the PNG, for a page whose CSS supplies one
  --palette <file>   the allowed colours are every hex code in <file>; "none" turns the check off
                     (default: $EXCALIDRAW_PALETTE, or no colour check when that is unset)
  --check            run the checks before rendering, then stop, without a browser

Before rendering. Errors stop it and write nothing: a duplicate id, a reference to a missing
element, a colour outside the palette. Warnings are printed and it goes on: a binding written on
one side only, CJK text outside Excalifont (fontFamily 5, the only font that embeds CJK), emoji,
a duplicate seed, a line whose size disagrees with its points, text and originalText that differ.

After rendering. Each text is measured with the fonts the SVG embeds; text wider or taller than
its container, or wider than its own width, is reported as a warning.

Network. Nothing is sent: the page and its fonts come from the renderer, every other request is
refused (and fails the render, writing nothing), and Chrome resolves no hostname and has no route out.`;

function fail(message) {
  console.error(`render.mjs: ${message}`);
  process.exit(1);
}

function warn(lines) {
  for (const line of lines) console.error(`render.mjs: warning: ${line}`);
}

let values;
let positionals;
try {
  ({ values, positionals } = parseArgs({
    allowPositionals: true,
    options: {
      output: { type: "string", short: "o" },
      scale: { type: "string", short: "s" },
      "png-width": { type: "string" },
      width: { type: "string", short: "w", default: "1920" },
      svg: { type: "string" },
      transparent: { type: "boolean", default: false },
      palette: { type: "string" },
      check: { type: "boolean", default: false },
      help: { type: "boolean", short: "h", default: false },
    },
  }));
} catch (error) {
  fail(`${error.message}\n${usage}`);
}
if (values.help) {
  console.log(help);
  process.exit(0);
}
if (positionals.length !== 1) fail(usage);
if (values.scale !== undefined && values["png-width"] !== undefined) fail("--scale and --png-width are alternatives; pass one");

const inputFile = resolve(positionals[0]);
const scale = Number(values.scale ?? "2");
const pngWidth = values["png-width"] === undefined ? undefined : Number(values["png-width"]);
const maxWidth = Number(values.width);
if (!(scale > 0) || !(maxWidth > 0) || (pngWidth !== undefined && !(pngWidth > 0))) {
  fail("--scale, --png-width and --width must be positive numbers");
}
const outputFile = resolve(values.output ?? inputFile.replace(/\.excalidraw$/, "") + ".png");
const rendererDir = dirname(fileURLToPath(import.meta.url));

if (!existsSync(inputFile)) fail(`input not found: ${inputFile}`);
let diagram;
try {
  diagram = parseDiagram(readFileSync(inputFile, "utf8"));
} catch (error) {
  fail(`${inputFile}: ${error.message}`);
}

let palette = null;
const paletteSource = values.palette ?? process.env.EXCALIDRAW_PALETTE;
if (paletteSource && paletteSource !== "none") {
  const paletteFile = resolve(paletteSource);
  if (!existsSync(paletteFile)) fail(`palette not found: ${paletteFile}`);
  palette = readPalette(readFileSync(paletteFile, "utf8"));
  if (palette.size === 0) fail(`${paletteFile} lists no hex colors`);
}

const lint = lintDiagram(diagram, palette);
warn(lint.warnings);
if (lint.errors.length > 0) fail(`${inputFile} has ${lint.errors.length} problem(s), nothing written:\n${lint.errors.join("\n")}`);
if (values.check) {
  console.log(`${inputFile}: ok`);
  process.exit(0);
}

const assets = {
  pageFile: join(rendererDir, "page.html"),
  bundleFile: join(rendererDir, "dist/excalidraw.mjs"),
  fontsDir: join(rendererDir, "dist/fonts"),
};
if (!existsSync(assets.bundleFile)) {
  fail(`${assets.bundleFile} is missing: run this through excalidraw-render, which home-manager builds`);
}

const { chromium } = await import("playwright-core");
let browser;
try {
  browser = await launchChrome(chromium);
} catch (error) {
  fail(`could not launch Google Chrome (${error.message.split("\n")[0]}). Install Chrome and retry.`);
}

const blockedUrls = new Set();
let png;
let svg;
let measurements;
try {
  const viewportWidth = Math.ceil(Math.max(maxWidth, pngWidth ?? 0));
  const page = await browser.newPage({
    viewport: { width: viewportWidth, height: 1200 },
    deviceScaleFactor: pngWidth === undefined ? scale : 1,
  });
  await page.route("**/*", (route) => {
    const url = new URL(route.request().url());
    const file = url.origin === ORIGIN ? locateAsset(url.pathname, assets) : null;
    if (!file) {
      blockedUrls.add(url.href);
      return route.abort("blockedbyclient");
    }
    return route.fulfill({
      status: 200,
      contentType: CONTENT_TYPES[extname(file)],
      body: readFileSync(file),
    });
  });
  await page.goto(`${ORIGIN}/page.html`);
  await page.waitForFunction("window.__moduleReady === true", null, { timeout: 60000 });
  const result = await page.evaluate(
    ([data, options]) => window.renderDiagram(data, options),
    [diagram, { transparent: values.transparent }],
  );
  if (!result.success) throw new Error(`Excalidraw could not render ${inputFile}: ${result.error}`);
  measurements = result.measurements;
  await page.waitForLoadState("networkidle");
  svg = await page.$eval("#root svg", (element) => element.outerHTML);

  // The SVG keeps its own size; only the PNG is resized. A vector scales without blur, so --png-width
  // sets the SVG's display size and screenshots it at one device pixel per CSS pixel.
  const height = await page.$eval(
    "#root svg",
    (element, targetWidth) => {
      if (targetWidth) {
        const ratio = targetWidth / element.width.baseVal.value;
        element.setAttribute("height", String(element.height.baseVal.value * ratio));
        element.setAttribute("width", String(targetWidth));
      }
      return element.getBoundingClientRect().height;
    },
    pngWidth ?? 0,
  );
  await page.setViewportSize({ width: viewportWidth, height: Math.max(1200, Math.ceil(height)) });
  png = await (await page.$("#root svg")).screenshot({ omitBackground: values.transparent });
} catch (error) {
  await browser.close();
  fail(error.message);
}
await browser.close();

if (blockedUrls.size > 0) {
  fail(`blocked ${blockedUrls.size} outbound request(s), nothing written:\n${[...blockedUrls].join("\n")}`);
}

try {
  if (values.svg) writeFileSync(resolve(values.svg), svg);
  writeFileSync(outputFile, png);
} catch (error) {
  fail(`could not write output: ${error.message}`);
}
warn(textFitWarnings(diagram.elements, measurements));
console.log(outputFile);
