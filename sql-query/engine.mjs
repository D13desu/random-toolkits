import {catalog} from './catalog.mjs';
export {catalog};
export const categories = [
  {Id:'users',Title:'Users & Security'},
  {Id:'health',Title:'Database Health'},
  {Id:'performance',Title:'Performance'},
  {Id:'maintenance',Title:'Maintenance'},
  {Id:'connections',Title:'Connections & Sessions'},
  {Id:'troubleshooting',Title:'Troubleshooting'},
];
function text(value) {
  const result=String(value ?? '');
  if(result.length>4096 || /[\x00-\x1f\x7f]/.test(result))throw Error('Use up to 4096 characters without control characters.');
  return result;
}
export function identifier(value) {
  const name=text(value);
  if(!name.trim() || name.length>128)throw Error('Enter an identifier of 1–128 characters.');
  return '['+name.replaceAll(']',']]')+']';
}
export function literal(value) {return value===null?'NULL':"N'"+text(value).replaceAll("'","''")+"'";}
function decimal(value) {
  const raw=text(value);
  if(!/^-?(?:\d+(?:\.\d+)?|\.\d+)$/.test(raw))throw Error('Use a decimal number with a period separator.');
  const negative=raw.startsWith('-');let [whole,fraction='']=raw.replace(/^-/,'').split('.');
  whole=(whole||'0').replace(/^0+(?=\d)/,'');fraction=fraction.replace(/0+$/,'');
  const coefficient=BigInt(whole+fraction);
  if(fraction.length>28 || coefficient>79228162514264337593543950335n)throw Error('Value exceeds the supported decimal precision/range.');
  return {coefficient:negative?-coefficient:coefficient,scale:fraction.length,value:(negative&&coefficient!==0n?'-':'')+whole+(fraction?'.'+fraction:'')};
}
function compareDecimal(a,b) {const scale=Math.max(a.scale,b.scale);const x=a.coefficient*10n**BigInt(scale-a.scale),y=b.coefficient*10n**BigInt(scale-b.scale);return x<y?-1:x>y?1:0;}
export function parameter(p,value) {
  switch(p.Kind||'Identifier') {
    case 'Identifier': return identifier(value);
    case 'Literal': return literal(value);
    case 'Integer': {
      const raw=text(value);if(!/^-?\d+$/.test(raw))throw Error('Enter a whole number.');
      const number=BigInt(raw);
      if(number < -9223372036854775808n || number > 9223372036854775807n)throw Error('Value exceeds the signed 64-bit integer range.');
      if(p.Min!=null&&number<BigInt(p.Min))throw Error(`Must be at least ${p.Min}.`);
      if(p.Max!=null&&number>BigInt(p.Max))throw Error(`Must be at most ${p.Max}.`);
      return number.toString();
    }
    case 'Decimal': {
      const result=decimal(value);
      if(p.Min!=null&&compareDecimal(result,decimal(p.Min))<0)throw Error(`Must be at least ${p.Min}.`);
      if(p.Max!=null&&compareDecimal(result,decimal(p.Max))>0)throw Error(`Must be at most ${p.Max}.`);
      return result.value;
    }
    case 'Enum': {
      const selected=(p.AllowedValues||[]).find(option=>String(option).toLowerCase()===String(value).toLowerCase());
      if(selected==null)throw Error(`Choose ${(p.AllowedValues||[]).join(', ')}.`);
      return String(selected);
    }
    default: throw Error('Unsupported parameter kind.');
  }
}
export function defaults(id) {
  const q=catalog.find(q=>q.Id===id);if(!q)throw Error('Unknown SQL template.');
  return Object.fromEntries(q.Parameters.map(p=>[p.Name,p.Default??'']));
}
export function buildSql(id,values={}) {
  const q=catalog.find(q=>q.Id===id);if(!q)throw Error('Unknown SQL template.');
  const replacements=Object.create(null);
  for(const p of q.Parameters){
    try{replacements[p.Name]=parameter(p,Object.hasOwn(values,p.Name)?values[p.Name]:p.Default??'');}
    catch(e){throw Error(`${p.Name}: ${e.message}`);}
  }
  // Single-pass replacement: placeholders inside user text remain quoted data.
  const sql=q.Sql.replace(/\{\{([A-Za-z][A-Za-z0-9]*)\}\}/g,(_,name)=>{
    if(!Object.hasOwn(replacements,name))throw Error(`Undeclared SQL parameter: ${name}`);
    return replacements[name];
  });
  return {sql,snippet:q};
}
