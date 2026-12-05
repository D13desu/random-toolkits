import { parseAllDocuments, visit, isCollection } from './vendor/yaml.mjs';
export const MAX_YAML_BYTES = 1024 * 1024;
export function formatYAML(input) {
  if (input.length > MAX_YAML_BYTES || new TextEncoder().encode(input).length > MAX_YAML_BYTES) throw new Error('Format YAML up to 1 MiB.');
  const documents = parseAllDocuments(input, { intAsBigInt: true, uniqueKeys: true, strict: true });
  if (!documents.length) return input.trimEnd() ? input.trimEnd() + '\n' : '';
  const output = documents.map(document => {
    const problem = document.errors[0] || document.warnings[0];
    if (problem) throw new Error(problem.message);
    // Do not convert through JavaScript objects: preserve comments, aliases,
    // custom mapping keys and exact integer values without expanding aliases.
    visit(document, (_key, node) => { if (isCollection(node)) node.flow = false; });
    return document.toString({ indent: 2, lineWidth: 0 });
  }).join('');
  if (new TextEncoder().encode(output).length > 4 * MAX_YAML_BYTES) throw new Error('Formatted YAML exceeds 4 MiB. Try a smaller document.');
  return output;
}
