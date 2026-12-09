/* Local image editing, isolated HTML preview, Office extraction. */
(function(){
"use strict";
const decoder=new TextDecoder(), max=2*1024*1024;
async function unzipOffice(buffer){
 const a=new Uint8Array(buffer),v=new DataView(buffer);let end=-1;
 for(let i=a.length-22;i>=Math.max(0,a.length-65557);i--)if(v.getUint32(i,true)===0x06054b50&&i+22+v.getUint16(i+20,true)===a.length){end=i;break}
 if(end<0||v.getUint16(end+4,true)||v.getUint16(end+6,true))throw Error("Некорректный архив Office.");
 const count=v.getUint16(end+10,true);let offset=v.getUint32(end+16,true),total=0;const out=new Map();
 if(count>400||offset>end)throw Error("Слишком сложный документ.");
 for(let i=0;i<count;i++){
 if(offset+46>end||v.getUint32(offset,true)!==0x02014b50)throw Error("Некорректная структура документа.");
 const flags=v.getUint16(offset+8,true),method=v.getUint16(offset+10,true),packed=v.getUint32(offset+20,true),size=v.getUint32(offset+24,true),n=v.getUint16(offset+28,true),extra=v.getUint16(offset+30,true),comment=v.getUint16(offset+32,true),local=v.getUint32(offset+42,true);
 if(offset+46+n+extra+comment>end)throw Error("Некорректный архив.");
 const name=decoder.decode(a.subarray(offset+46,offset+46+n));offset+=46+n+extra+comment;
 if(!/^(?:word\/document\.xml|xl\/(?:sharedStrings\.xml|workbook\.xml|worksheets\/sheet\d+\.xml)|ppt\/slides\/slide\d+\.xml)$/.test(name))continue;
 if(flags&1||size>max||total+size>max||local+30>a.length||v.getUint32(local,true)!==0x04034b50)throw Error("Документ превышает безопасный предел.");
 const start=local+30+v.getUint16(local+26,true)+v.getUint16(local+28,true);
 if(start+packed>a.length||out.has(name))throw Error("Некорректный архив.");
 let bytes=a.subarray(start,start+packed);
 if(method===8){if(typeof DecompressionStream!=="function")throw Error("Браузер не поддерживает распаковку Office.");const reader=new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();let chunks=[],len=0;try{while(true){const {done,value}=await reader.read();if(done)break;len+=value.length;if(len>size||len>max){await reader.cancel();throw Error("Документ слишком большой.")}chunks.push(value)}bytes=new Uint8Array(len);let p=0;for(const c of chunks){bytes.set(c,p);p+=c.length}}finally{reader.releaseLock()}}
 else if(method!==0)throw Error("Неизвестный метод сжатия.");
 if(bytes.length!==size)throw Error("Повреждённый архив.");
 total+=bytes.length;out.set(name,decoder.decode(bytes));
 }return out;
}
function xmlDoc(s){if(!s||/<!DOCTYPE|<!ENTITY/i.test(s))throw Error("Недопустимый XML.");const d=new DOMParser().parseFromString(s,"application/xml");if(d.getElementsByTagName("parsererror").length)throw Error("Ошибка XML документа.");return d}
const tags=(d,n)=>Array.from(d.getElementsByTagNameNS("*",n));
const textOf=(d,n)=>tags(d,n).map(x=>x.textContent).join("");
async function readOffice(file){
 const files=await unzipOffice(await file.arrayBuffer());let text="";
 if(/\.docx$/i.test(file.name)){const d=xmlDoc(files.get("word/document.xml"));text=tags(d,"p").map(p=>textOf(p,"t")).join("\n")}
 else if(/\.pptx$/i.test(file.name)){const keys=[...files.keys()].filter(k=>/^ppt\/slides\/slide\d+\.xml$/.test(k)).sort((a,b)=>parseInt(a.match(/\d+/)[0])-parseInt(b.match(/\d+/)[0]));text=keys.slice(0,50).map((k,i)=>"Слайд "+(i+1)+"\n"+tags(xmlDoc(files.get(k)),"p").map(p=>textOf(p,"t")).join("\n")).join("\n\n")}
 else if(/\.xlsx$/i.test(file.name)){const strings=files.has("xl/sharedStrings.xml")?tags(xmlDoc(files.get("xl/sharedStrings.xml")),"si").map(x=>textOf(x,"t")):[];const keys=[...files.keys()].filter(k=>/^xl\/worksheets\/sheet\d+\.xml$/.test(k)).sort((a,b)=>parseInt(a.match(/\d+/)[0])-parseInt(b.match(/\d+/)[0]));text=keys.slice(0,20).map((k,i)=>"Лист "+(i+1)+"\n"+tags(xmlDoc(files.get(k)),"row").slice(0,2000).map(row=>tags(row,"c").slice(0,100).map(c=>{const type=c.getAttribute("t"),value=textOf(c,"v");return (c.getAttribute("r")||"")+": "+(type==="s"?strings[Number(value)]||"":type==="inlineStr"?textOf(c,"t"):value)+(tags(c,"f").length?" [формула: "+textOf(c,"f")+"]":"")}).join(" | ")).join("\n")).join("\n\n")}
 if(!text.trim())throw Error("В документе нет доступного текста.");
 return text.length>48000?text.slice(0,48000)+"\n[Текст сокращён до 48000 символов]":text;
}
let source=null,epoch=0,rotation=0;
const el=id=>document.getElementById(id);
function resetImage(){epoch++;source=null;rotation=0;el("imageInput").value="";el("imageCanvas").width=1;el("imageCanvas").height=1;el("imageStatus").textContent="Выбери изображение.";for(const [id,v] of [["imageBrightness",100],["imageContrast",100],["imageGray",0],["imageCrop",100]])el(id).value=v}
async function loadImage(file){const version=++epoch;if(!file)return;if(file.size>15*1024*1024||!/^image\/(?:jpeg|png|webp|gif|bmp|heic|heif|avif)$/i.test(file.type)){el("imageStatus").textContent="Выбери поддерживаемое изображение до 15 МБ.";return}const url=URL.createObjectURL(file);try{const image=new Image();image.src=url;await image.decode();if(version!==epoch)return;if(image.width*image.height>40000000)throw Error("Слишком большое изображение.");source=image;rotation=0;drawImage();el("imageStatus").textContent=image.width+" × "+image.height}catch(e){if(version===epoch)el("imageStatus").textContent="Не удалось открыть изображение."}finally{URL.revokeObjectURL(url)}}
function drawImage(){if(!source)return;const c=el("imageCanvas"),ctx=c.getContext("2d"),crop=Number(el("imageCrop").value)/100,sw=source.width*crop,sh=source.height*crop,scale=Math.min(1,1600/Math.max(sw,sh)),w=Math.max(1,Math.round(sw*scale)),h=Math.max(1,Math.round(sh*scale)),turned=rotation%180!==0;c.width=turned?h:w;c.height=turned?w:h;ctx.translate(c.width/2,c.height/2);ctx.rotate(rotation*Math.PI/180);ctx.drawImage(source,(source.width-sw)/2,(source.height-sh)/2,sw,sh,-w/2,-h/2,w,h);const data=ctx.getImageData(0,0,c.width,c.height),b=Number(el("imageBrightness").value)/100,k=Number(el("imageContrast").value)/100,g=Number(el("imageGray").value)/100;for(let i=0;i<data.data.length;i+=4){const d=data.data,y=.2126*d[i]+.7152*d[i+1]+.0722*d[i+2];for(let j=0;j<3;j++)d[i+j]=((d[i+j]*(1-g)+y*g)*b-128)*k+128}ctx.setTransform(1,0,0,1,0,0);ctx.putImageData(data,0,0)}
function rotateImage(){rotation=(rotation+90)%360;drawImage()}
function imageBlob(){return new Promise((resolve,reject)=>{if(!source)return reject(Error("Выбери изображение."));el("imageCanvas").toBlob(b=>b?resolve(b):reject(Error("Не удалось создать файл.")),"image/png")})}
function openPreview(text){el("previewCode").value=String(text||"").slice(0,100000);el("previewFrame").srcdoc="";const d=el("previewDialog");if(!d.open)d.showModal()}
function runPreview(){const raw=el("previewCode").value;const doc=document.implementation.createHTMLDocument("");const template=doc.createElement("template");template.innerHTML=raw;const root=template.content;for(const x of root.querySelectorAll("script,iframe,frame,frameset,object,embed,link,meta,base,form,input,button,textarea,select,video,audio,source,svg,math,template"))x.remove();for(const x of root.querySelectorAll("*"))for(const at of Array.from(x.attributes)){if(/^on/i.test(at.name)||/^(?:src|srcset|href|action|formaction|poster|ping|background|data|xlink:href)$/i.test(at.name))x.removeAttribute(at.name)}el("previewFrame").srcdoc="<!doctype html><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; form-action 'none'; base-uri 'none'\">"+template.innerHTML}
function clearPreview(){el("previewFrame").srcdoc="";el("previewCode").value=""}
window.ChatGPTRLocal={readOffice,resetImage,loadImage,drawImage,rotateImage,imageBlob,openPreview,runPreview,clearPreview};
})();
