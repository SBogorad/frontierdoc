import path from "node:path";
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
const uiRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const rz = require(uiAssetPath(uiRoot, "priv/ui/route_studio_zoom.js"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS: ${name}`);
}

test("1. clampZoom bounds strictly between 50% and 300%", () => {
  assert.equal(rz.clampZoom(0.1), 0.5);
  assert.equal(rz.clampZoom(1.5), 1.5);
  assert.equal(rz.clampZoom(5.0), 3.0);
  assert.equal(rz.clampZoom("bad"), 1.0);
});

test("2. computeViewBox halves dimensions cleanly at 200% zoom (centered)", () => {
  const vb = rz.computeViewBox({ x: 0, y: 0, w: 1000, h: 400 }, 2.0, 0, 0);
  assert.equal(vb.w, 500);
  assert.equal(vb.h, 200);
  assert.equal(vb.x, 250);
  assert.equal(vb.y, 100);
  assert.equal(vb.attr, "250 100 500 200");
});

test("3. computeViewBox applies pan offset cleanly", () => {
  const vb = rz.computeViewBox({ x: 0, y: 0, w: 1000, h: 400 }, 2.0, 100, -50);
  assert.equal(vb.x, 350);
  assert.equal(vb.y, 50);
});

test("4. attachZoomController updates viewBox and resets to 100%", () => {
  let currentAttr = "0 0 800 400";
  const fakeSvg = {
    dataset: {},
    style: {},
    getAttribute: () => currentAttr,
    setAttribute: (_k, v) => { currentAttr = v; }
  };
  const ctrl = rz.attachZoomController(fakeSvg, null);
  ctrl.zoomBy(1.0); // -> 2.0
  assert.equal(currentAttr, "200 100 400 200");
  ctrl.reset();
  assert.equal(currentAttr, "0 0 800 400");
});

console.log(`ROUTE_STUDIO_ZOOM_TEST_OK ${passed}/${passed}`);
