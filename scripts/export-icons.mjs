import { execFileSync } from "node:child_process";
import {
  readdirSync,
  copyFileSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";

// Export launcher and web formats from the same square artwork. Requires ImageMagick 7.
// The native macOS iconset includes one system-sized margin. Mobile icons stay full bleed.
const root = fileURLToPath(new URL("../", import.meta.url));
const source = join(
  root,
  "apps/harmony/AppScope/resources/base/media/logo.png",
);
const desktop = join(root, "apps/desktop/src-tauri/icons");
const web = join(root, "apps/web/public");
const temp = mkdtempSync(join(tmpdir(), "app-icons-"));
const rounded = join(temp, "rounded.png");
const magick = (...args) => execFileSync("magick", args);
const png = (file, size, base = rounded) =>
  magick(base, "-resize", size + "x" + size, "-strip", "PNG32:" + file);
const ico = (file, sizes) =>
  magick(rounded, "-strip", "-define", "icon:auto-resize=" + sizes, file);
function svg(file) {
  const icon = magick(
    rounded,
    "-resize",
    "128x128",
    "-strip",
    "PNG32:-",
  ).toString("base64");
  writeFileSync(
    file,
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" width="128" height="128"><image width="128" height="128" href="data:image/png;base64,' +
      icon +
      '"/></svg>\n',
  );
}
function mac() {
  const folder = join(temp, "App.iconset");
  mkdirSync(folder);
  for (const n of [16, 32, 128, 256, 512]) {
    for (const scale of [1, 2]) {
      const s = n * scale;
      const name = "icon_" + n + "x" + n + (scale === 2 ? "@2x" : "") + ".png";
      magick(
        rounded,
        "-resize",
        String(Math.round(s * 0.81)),
        "-gravity",
        "center",
        "-background",
        "none",
        "-extent",
        s + "x" + s,
        "-strip",
        "PNG32:" + join(folder, name),
      );
    }
  }
  execFileSync("iconutil", [
    "-c",
    "icns",
    "-o",
    join(desktop, "icon.icns"),
    folder,
  ]);
}
try {
  magick(
    source,
    "(",
    "-size",
    "1024x1024",
    "xc:none",
    "-fill",
    "white",
    "-draw",
    "roundrectangle 0,0 1023,1023 222,222",
    ")",
    "-alpha",
    "set",
    "-compose",
    "DstIn",
    "-composite",
    "-strip",
    "PNG32:" + rounded,
  );
  for (const name of ["32x32", "64x64", "128x128", "128x128@2x", "icon"]) {
    const size =
      name === "icon" ? 512 : parseInt(name) * (name.endsWith("@2x") ? 2 : 1);
    png(join(desktop, name + ".png"), size);
  }
  ico(join(desktop, "icon.ico"), "256,128,96,64,48,32,24,16");
  if (process.platform === "darwin") mac();
  const mobile = join(root, "apps/app/assets");
  copyFileSync(source, join(mobile, "icon.png"));
  // Leave the launcher mask and the adaptive icon's motion area to Android.
  magick(
    source,
    "-resize",
    "752x752",
    "-virtual-pixel",
    "edge",
    "-define",
    "distort:viewport=1024x1024-136-136",
    "-distort",
    "SRT",
    "0",
    "+repage",
    "-strip",
    "PNG24:" + join(mobile, "adaptive-icon.png"),
  );
  png(join(mobile, "splash-icon.png"), 1024, source);
  ico(join(web, "favicon.ico"), "48,32,16");
  svg(join(web, "favicon.svg"));
  png(join(web, "favicon.png"), 128);
  png(join(web, "apple-touch-icon.png"), 180, source);
  for (const size of [30, 44, 71, 89, 107, 142, 150, 284, 310]) {
    png(join(desktop, "Square" + size + "x" + size + "Logo.png"), size);
  }
  png(join(desktop, "StoreLogo.png"), 50);
  // Keep the checked-in Tauri mobile presets in sync with the Expo assets.
  for (const file of readdirSync(join(desktop, "ios")).filter((name) =>
    name.endsWith(".png"),
  )) {
    const out = join(desktop, "ios", file);
    const width = magick("identify", "-format", "%w", out).toString();
    magick(source, "-resize", width, "-strip", "PNG24:" + out);
  }
  const densities = { mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 };
  for (const [bucket, ratio] of Object.entries(densities)) {
    const out = join(desktop, "android", "mipmap-" + bucket);
    png(join(out, "ic_launcher.png"), 48 * ratio);
    png(join(out, "ic_launcher_round.png"), 48 * ratio);
    png(
      join(out, "ic_launcher_foreground.png"),
      108 * ratio,
      join(mobile, "adaptive-icon.png"),
    );
  }
} finally {
  rmSync(temp, { recursive: true, force: true });
}
