// Optional development helper. No package is installed or bundled by this tool.
// Read a generated SVG from stdin and return the raster to the Python verifier.
const sharp = require(process.env.PREVIEW_SHARP || "sharp");
const svg = require("node:fs").readFileSync(0);
sharp(svg).png().toBuffer().then(bytes => process.stdout.write(bytes)).catch(error => {
    console.error(error.message);
    process.exitCode = 1;
});
