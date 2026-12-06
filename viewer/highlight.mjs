// Literal, case-insensitive matches. Returned offsets refer to the original text.
export function matchRanges(text,search,limit=2000) {
 if(!search || limit<=0)return [];
 const folded=text.toLowerCase(),needle=search.toLowerCase(),ranges=[];
 for(let at=0;ranges.length<limit;){const start=folded.indexOf(needle,at);if(start<0)break;at=start+needle.length;ranges.push({start,end:at});}
 // Case conversion can expand a character (e.g. İ -> i + combining dot).
 if(folded.length!==text.length && ranges.length){
  const boundaries=ranges.flatMap(r=>[{offset:r.start,end:false,range:r,key:'start'},{offset:r.end,end:true,range:r,key:'end'}]);
  let original=0,cursor=0,index=0;
  for(const char of text){const length=char.toLowerCase().length;while(index<boundaries.length&&boundaries[index].offset<=cursor+length){const b=boundaries[index++];b.range[b.key]=b.offset===cursor?original:b.offset===cursor+length?original+char.length:b.end?original+char.length:original;}original+=char.length;cursor+=length;if(index===boundaries.length)break;}
 }
 const merged=[];for(const range of ranges){const previous=merged.at(-1);if(previous&&range.start<=previous.end)previous.end=Math.max(previous.end,range.end);else merged.push(range);}
 return merged;
}
export function highlightText(element,text,search,budget={remaining:2000}) {
 text=String(text);const ranges=matchRanges(text,search,budget.remaining),nodes=[];let from=0;
 for(const range of ranges){if(range.start>from)nodes.push(document.createTextNode(text.slice(from,range.start)));const mark=document.createElement('mark');mark.className='search-match';mark.textContent=text.slice(range.start,range.end);nodes.push(mark);from=range.end;}
 if(from<text.length || !nodes.length)nodes.push(document.createTextNode(text.slice(from)));
 element.replaceChildren(...nodes);budget.remaining-=ranges.length;
}
