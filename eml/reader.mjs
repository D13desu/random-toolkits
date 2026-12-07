import { parseEML, MAX_EML_BYTES } from "./parser.mjs";
import { parseMSG } from "./msg.mjs";
export const compoundSignature = (bytes) =>
  [208, 207, 17, 224, 161, 177, 26, 225].every((n, i) => bytes[i] === n);
export async function readMessage(bytes, { name = "message.eml" } = {}) {
  if (bytes.length > MAX_EML_BYTES)
    throw Error("Choose an EML or MSG file up to 25 MiB.");
  const analysis = compoundSignature(bytes)
    ? await parseMSG(bytes, { name })
    : await parseEML(bytes, { name });
  analysis.report.format ??= "eml";
  analysis.report.originalAvailable ??= true;
  for (const a of analysis.report.attachments)
    a.inspectable =
      !!a.inspectable ||
      (a.decoded &&
        (a.type === "message/rfc822" || /\.(eml|msg)$/i.test(a.filename)));
  return analysis;
}
