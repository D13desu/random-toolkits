import { inspectFile } from "./file.mjs";
import { identifyWithLibmagic } from "./libmagic.mjs";
self.onmessage = async ({ data }) => {
  try {
    if (data.file.size > 100 * 1024 * 1024)
      throw Error("File exceeds 100 MiB.");
    const buffer = await data.file.arrayBuffer();
    const result = inspectFile(buffer, data.file.name);
    self.postMessage({
      progress: "Loading the local libmagic identification engine…",
    });
    try {
      result.identification = await identifyWithLibmagic(
        new Uint8Array(buffer),
      );
    } catch {
      // Do not turn a load/CSP/Wasm error into an apparently successful match.
      result.identification = {
        engine: "Basic built-in detector (fallback)",
        description: result.format,
        fallback: true,
      };
      result.warnings.push(
        "libmagic identification was unavailable. Showing the basic built-in detection and any PE details instead. Reload online in a WebAssembly-capable browser to retry.",
      );
    }
    const { format, confidence, extensions, extensionCheck } = result;
    result.basicDetection = { format, confidence, extensions, extensionCheck };
    result.format = result.identification.description;
    delete result.confidence;
    delete result.extensions;
    delete result.extensionCheck;
    self.postMessage({ progress: "Calculating SHA-256 of the original file…" });
    result.sha256 = Array.from(
      new Uint8Array(await crypto.subtle.digest("SHA-256", buffer)),
      (b) => b.toString(16).padStart(2, "0"),
    ).join("");
    self.postMessage({ result });
  } catch (error) {
    self.postMessage({ error: error.message });
  }
};
