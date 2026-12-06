import { parseHar } from "./har.mjs";
import { parseLnk } from "./lnk.mjs";
import { analyseBinary } from "./binary.mjs";
self.onmessage = async ({ data }) => {
  try {
    const { file, kind, minLength } = data;
    const limit = kind === "har" ? 50 : kind === "lnk" ? 2 : 100;
    if (file.size > limit * 1024 * 1024)
      throw Error(`File exceeds ${limit} MiB.`);
    const buffer = await file.arrayBuffer();
    let report;
    if (kind === "har")
      report = parseHar(
        new TextDecoder("utf-8", { fatal: true })
          .decode(buffer)
          .replace(/^\uFEFF/, ""),
      );
    else if (kind === "lnk") report = parseLnk(buffer);
    else if (kind === "binary") report = analyseBinary(buffer, minLength);
    else throw Error("Unknown analysis tool.");
    report.source = {
      name: file.name,
      size: file.size,
      sha256: Array.from(
        new Uint8Array(await crypto.subtle.digest("SHA-256", buffer)),
        (b) => b.toString(16).padStart(2, "0"),
      ).join(""),
    };
    self.postMessage({ report });
  } catch (error) {
    self.postMessage({ error: error.message });
  }
};
