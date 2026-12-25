import assert from "node:assert/strict";
import test from "node:test";

import { latestInstaller, totalReleaseDownloads } from "./downloads.js";

test("counts installer assets across GitHub releases", () => {
  const releases = [
    { assets: [
      { name: "BetterTot-0.3.1.pkg", download_count: 3 },
      { name: "BetterTot-0.3.1.zip", download_count: 2 },
      { name: "checksums.txt", download_count: 50 },
    ] },
    { assets: [{ name: "BetterTot-0.3.0.PKG", download_count: 4 }] },
  ];

  assert.equal(totalReleaseDownloads(releases), 9);
});

test("rejects malformed GitHub release data", () => {
  assert.throws(
    () => totalReleaseDownloads([{ assets: [{ name: "BetterTot.pkg", download_count: -1 }] }]),
    /Invalid GitHub release data/
  );
});

test("links to the newest published installer", () => {
  const url = "https://github.com/saaivignesh20/BetterTot/releases/download/v0.5.0/BetterTot-0.5.0.pkg";
  const releases = [
    { tag_name: "v0.6.0", draft: false, prerelease: true, assets: [] },
    { tag_name: "v0.5.0", draft: false, prerelease: false, assets: [
      { name: "BetterTot-0.5.0.zip", browser_download_url: "https://example.com/zip" },
      { name: "BetterTot-0.5.0.pkg", browser_download_url: url },
    ] },
  ];

  assert.deepEqual(latestInstaller(releases), { version: "0.5.0", url });
  assert.equal(latestInstaller([]), null);
});
