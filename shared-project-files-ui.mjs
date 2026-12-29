// Real dialog UI; private bytes only after an explicit preview/download action.
const sizes=v=>v<1024?v+" Б":Math.ceil(v/1024)+" КБ";
const stateLabels={prepared:"Загрузка не начата",claimed:"Загрузка проверяется",verified:"Файл проверен, ожидает прикрепления",deleting:"Ожидает физического удаления"};
const messages={saved:"Файл сохранён.",replayed:"Действие подтверждено.",deleted:"Файл удалён с сервера.",conflict:"Проект изменился. Проверь список и прикрепи проверенный файл.",receipt_unconfirmed:"Ответ сервера не подтверждён. Не загружай повторно; обнови список.",cleanup_pending:"Удаление или загрузка ещё не подтверждены сервером.",verification_pending:"Содержимое файла не подтверждено.",invalid:"Формат или размер файла не принят.",unsupported:"Формат не поддерживается.",capacity:"Достигнут лимит файлов.",unavailable:"Действие сейчас недоступно."};
export function createProjectFilesPanel({root,client,isCurrent=()=>true,onRevision=async()=>{},confirmAction=message=>globalThis.confirm(message),doc=root.ownerDocument||document}){
 let busy=false,view=null,notice="",blobUrl=null,chosen=null,closed=false;
 const alive=()=>!closed&&isCurrent();
 const clearPreview=()=>{if(blobUrl){URL.revokeObjectURL(blobUrl);blobUrl=null;}};
 const element=(tag,text=null)=>{const e=doc.createElement(tag);if(text!==null)e.textContent=text;return e;};
 function button(label,fn,disabled=false){const b=element("button",label);b.type="button";b.className="outline-btn";b.disabled=busy||disabled;b.addEventListener("click",fn);return b;}
 function render(){
  if(!alive())return;clearPreview();root.replaceChildren();
  const status=element("p",notice);status.setAttribute("role","status");root.append(status);
  if(!view){root.append(button("Обновить",()=>refresh()));return;}
  const picker=element("input");picker.type="file";picker.accept=".png,.jpg,.jpeg,.webp,.gif,.txt,.csv,.pdf,.docx,.xlsx,.pptx";picker.disabled=busy;picker.addEventListener("change",()=>{chosen=picker.files?.[0]||null;render();});
  root.append(picker,element("p",chosen?chosen.name+" · "+sizes(chosen.size):"До 10 МБ на файл. Файл не отправляется ИИ автоматически."));
  root.append(button("Загрузить",()=>{if(chosen&&confirmAction("Сохранить этот файл в приватном облаке проекта?")){const file=chosen;chosen=null;void act(()=>client.upload(file,true));}},!chosen),button("Обновить",()=>refresh()));
  for(const item of view.files){const row=element("div");row.className="project-file-row";row.append(element("p",item.name+" · "+sizes(item.bytes)));
   row.append(button("Открыть",()=>open(item,false),!item.mime.startsWith("image/")&&!["text/plain","text/csv"].includes(item.mime)),button("Скачать",()=>open(item,true)),button("Удалить",()=>{if(confirmAction("Удалить файл из проекта и с сервера?"))void act(()=>client.remove(item.id,true));}));root.append(row);}
  for(const item of view.pending){const row=element("div");row.className="project-file-row";row.append(element("p",item.name+" · "+stateLabels[item.state]));
   if(item.canCommit)row.append(button("Прикрепить",()=>{if(confirmAction("Прикрепить проверенный файл к текущей версии проекта?"))void act(()=>client.attach(item.id,true));}));
   if(item.state!=="claimed")row.append(button(item.state==="deleting"?"Проверить удаление":"Удалить",()=>{if(confirmAction("Удалить файл и проверить отсутствие на сервере?"))void act(()=>client.remove(item.id,true));}));
   root.append(row);}
 }
 async function refresh(){if(busy||!alive())return;busy=true;render();try{const r=await client.load();if(!alive())return;view=r.view||null;notice=r.state==="ready"?"Файлы проекта":r.state==="not_enabled"?"Серверное хранилище файлов пока недоступно.":"Не удалось получить файлы.";if(view)await onRevision(view.revision);}catch{if(alive()){view=null;notice="Сервер не подтвердил доступ.";}}finally{busy=false;render();}}
 async function act(fn){if(busy||!alive())return;busy=true;render();try{const r=await fn();if(!alive())return;view=r.view||client.current();notice=messages[r.state]||"Проверь состояние файла.";if(view)await onRevision(view.revision);}catch(e){if(alive()){notice=e.message==="unsupported_file"?"Формат или размер файла не поддерживается.":"Сервер не подтвердил действие. Обнови список.";}}finally{busy=false;render();}}
 async function open(item,download){if(busy||!alive())return;busy=true;render();let file=null;try{const r=await client.read(item.id);if(!alive())return;if(r.state==="ready")file=r;else notice=messages[r.state]||"Файл недоступен.";}catch{notice="Файл недоступен.";}finally{busy=false;render();}
  if(!file||!alive())return;
  if(download){const url=URL.createObjectURL(file.blob),a=element("a","Скачать");a.href=url;a.download=item.name;a.rel="noopener";root.append(a);a.click();setTimeout(()=>URL.revokeObjectURL(url),2000);return;}
  if(item.mime.startsWith("image/")){blobUrl=URL.createObjectURL(file.blob);const img=element("img");img.alt=item.name;img.src=blobUrl;img.className="project-file-preview";root.append(img);}
  else{const text=await file.blob.text();if(alive()){const pre=element("pre",text.slice(0,24000));pre.className="project-file-preview";root.append(pre);}}
 }
 function close(){closed=true;chosen=null;clearPreview();root.replaceChildren();}
 return Object.freeze({refresh,close});
}
