import { inspectFile } from "./file.mjs";
self.onmessage = async ({ data }) => {
  try {
    if (data.file.size > 100 * 1024 * 1024)
      throw Error("File exceeds 100 MiB.");
    const buffer = await data.file.arrayBuffer();
    const result = inspectFile(buffer, data.file.name);
    result.sha256 = Array.from(
      new Uint8Array(await crypto.subtle.digest("SHA-256", buffer)),
      (b) => b.toString(16).padStart(2, "0"),
    ).join("");
    self.postMessage({ result });
  } catch (error) {
    self.postMessage({ error: error.message });
  }
};
