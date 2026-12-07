import { readMessage } from "./reader.mjs";
const MAX = 25 * 1024 * 1024;
let analysis = null,
  source = null,
  stack = [];
self.onmessage = async ({ data: { id, action, payload } }) => {
  try {
    let result;
    if (action === "open") {
      const file = payload.file;
      if (!file || file.size > MAX)
        throw Error("Choose an EML or MSG file up to 25 MiB.");
      const next = await readMessage(new Uint8Array(await file.arrayBuffer()), {
        name: file.name,
      });
      source = file;
      analysis = next;
      stack = [];
      result = analysis.report;
    } else if (!analysis) throw Error("Open a message first.");
    else if (action === "inspect") {
      if (stack.length >= 5)
        throw Error("Nested message depth is limited to five.");
      const attachment = analysis.report.attachments.find(
        (a) => a.id === payload.id,
      );
      if (!attachment?.inspectable)
        throw Error("Attachment is not an inspectable message.");
      const factory = analysis.nested?.get(payload.id),
        bytes = analysis.payloads.get(payload.id);
      let next,
        nextSource = null;
      if (factory) next = await factory();
      else {
        if (!bytes) throw Error("Message attachment has no decoded bytes.");
        const activeBytes = stack.reduce(
          (n, s) => n + (s.source?.size || 0),
          source?.size || 0,
        );
        if (activeBytes + bytes.length > 100 * 1024 * 1024)
          throw Error("Nested message byte budget exceeds 100 MiB.");
        next = await readMessage(bytes, { name: attachment.filename });
        nextSource = new Blob([bytes], { type: "application/octet-stream" });
      }
      for (const a of next.report.attachments)
        a.inspectable =
          !!a.inspectable ||
          (a.decoded &&
            (a.type === "message/rfc822" || /\.(eml|msg)$/i.test(a.filename)));
      stack.push({ analysis, source });
      analysis = next;
      source = nextSource;
      analysis.report.messageContext = {
        depth: stack.length,
        parentFile: stack.at(-1).analysis.report.file,
        note: "This message has its own identity, authentication and routing scope. Parent headers are not inherited.",
      };
      result = analysis.report;
    } else if (action === "parent") {
      const parent = stack.pop();
      if (!parent) throw Error("Already viewing the root message.");
      ({ analysis, source } = parent);
      result = analysis.report;
    } else if (action === "attachment") {
      const bytes = analysis.payloads.get(payload.id);
      if (!bytes)
        throw Error("This part has no standalone decoded byte stream.");
      result = new Blob([bytes], { type: "application/octet-stream" });
    } else if (action === "source") {
      if (!source)
        throw Error(
          "Embedded MSG storage has no standalone original bytes. Return to the parent to download its container.",
        );
      result = source;
    } else if (action === "report")
      result = new Blob([JSON.stringify(analysis.report, null, 2)], {
        type: "application/json",
      });
    else throw Error("Unknown analyser operation.");
    self.postMessage({ id, result });
  } catch (error) {
    self.postMessage({
      id,
      error: error.message || "Unable to parse this message.",
    });
  }
};
