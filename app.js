(() => {
  const $ = (s, root=document) => root.querySelector(s);
  const $$ = (s, root=document) => [...root.querySelectorAll(s)];
    const SUPABASE_URL = "https://zzjfceazpjpavnyyigek.supabase.co";
  const SUPABASE_KEY = "sb_publishable_uZhcc1D66aEzG5xqoe1jcg_Ts7NZI3V";

  const supabase = window.supabase.createClient(
    SUPABASE_URL,
    SUPABASE_KEY
  );
  window.aiStudioSupabase = supabase;
  const genapi = window.AIStudioGenAPI.create(supabase);
  const modelLabels = window.AIStudioGenAPI.names;
  const workflows = window.AIStudioWorkflows;
  const attachmentsUI = window.AIStudioAttachments.create(supabase);
  const mountFiles = (prefix, button) => attachmentsUI.mount({ button: $(button), input: $("#" + prefix + "FileInput"), preview: $("#" + prefix + "Attachments"), status: $("#" + prefix + "AttachmentStatus") });
  const chatFiles = mountFiles("chat", "#attachButton");
  const compareFiles = mountFiles("compare", "#compareAttachButton");
  const multiFiles = mountFiles("multi", "#multiAttachButton");
  const researchUI = window.AIStudioResearch?.create(supabase);
  const noResearch = {mode:()=>"off",lock(){},clear(){},prepare:async()=>null,offerResume(){},resume:async id=>id};
  const chatResearch = researchUI?.mount($("#chatForm"),"chat","chat") || noResearch;
  const compareResearch = researchUI?.mount($("#comparePrompt").closest(".compare-input"),"compare","multi") || noResearch;
  const multiResearch = researchUI?.mount($("#multiChatForm"),"multi","multi") || noResearch;
  let chatSending = false;
  // Closed-build flag only; production default is unchanged. No fallback after selecting a shared route.
  const sharedRequested=window.RAVDIC_SHARED_SYNC_ENABLED===true;
  const NORMAL_GALLERY_SYNC_V2=false,NORMAL_GALLERY_WRITE_V2=false;let normalGallery=null;
  function closeNormalGallery(){normalGallery?.close();normalGallery=null;const nav=$('#galleryNav');if(nav)nav.hidden=true;}
  async function initNormalGallery(){if(!sharedRequested||!NORMAL_GALLERY_SYNC_V2||!currentUser)return;const owner=currentUser.id;try{const [{createWebCloudGalleryPreview},{mountWebCloudGallery}]=await Promise.all([import('./cloud-gallery-preview.mjs'),import('./cloud-gallery-preview-ui.mjs')]);if(currentUser?.id!==owner)return;const api=createWebCloudGalleryPreview(supabase,{enabled:true,writeEnabled:NORMAL_GALLERY_WRITE_V2,syncV2:true,baseUrl:supabase.supabaseUrl,publishableKey:supabase.supabaseKey});const cap=await api.capability();if(currentUser?.id!==owner||!cap.enabled){api.close();return;}normalGallery=mountWebCloudGallery($('#normalCloudGallery'),api,{enabled:true,writeEnabled:cap.writeEnabled,auth:supabase.auth});if(normalGallery)$('#galleryNav').hidden=false;}catch{closeNormalGallery();}}
  let sharedSync=null,sharedMulti=null,nativeMultiState=null,sharedMultiRows=[],sharedMultiCaps=null,sharedMultiCatalog=[];
  const CHAT_PROFILE_CANDIDATE=false,CHAT_MEMORY_CANDIDATE=false,BRANCH_PICKER_CANDIDATE=false,BRANCH_MEMORY_UI_CANDIDATE=false,BRANCH_WRITE_UI_CANDIDATE=false,MULTI_MEMORY_UI_CANDIDATE=false;
  let multiMemoryModule=null;
  let branchPickerModule=null;
  let chatSettingsModule=null,chatProfiles=null,showArchivedChats=false,chatSettingsBusy=false;
  function clearChatSettings(){chatProfiles=null;showArchivedChats=false;chatSettingsBusy=false;$('#chatSettingsBar')?.replaceChildren();$('#chatArchiveToggle')?.remove();}

  const pageNames = {chat:"Чат", compare:"Несколько ИИ", multi:"Мульти-ИИ", projects:"Проекты", tasks:"Задачи", gallery:"Галерея", models:"Модели"};
    const read = (key, fallback) => {
    try {
      const v = localStorage.getItem(key);
      return v ? JSON.parse(v) : fallback;
    } catch {
      return fallback;
    }
  };

  const save = (key, value) => {
    try {
      localStorage.setItem(key, JSON.stringify(value));
    } catch {}
  };

  let chats = [];
  let activeChatId = null;
  let currentUser = null;

  // Проекты и задачи загружаются из Supabase
  let tasks = [];
  let projects = [];
  let workspaceClient=null,workspaceView=null,workspaceState="loading",workspacePending=false,workspaceBusy=false,workspaceShowArchived=false,workspaceTaskFilter="all";
  let chatProject=null,multiProject=null;

  let toastTimer;
  const toast = (msg) => { const el=$("#toast"); el.textContent=msg; el.classList.add("show"); clearTimeout(toastTimer); toastTimer=setTimeout(()=>el.classList.remove("show"),2600); };
  
function renderSidebarProfile(user) {
  const button = document.querySelector("#profileButton");
  if (!button || !user) return;

  let savedProfile = {};
  try {
    savedProfile = JSON.parse(
      localStorage.getItem("aiStudioProfile") || "{}"
    );
  } catch {}

  const metadata = user.user_metadata || {};

  const name =
    metadata.profile_name ||
    metadata.full_name ||
    metadata.name ||
    savedProfile.name ||
    user.email?.split("@")[0] ||
    "Пользователь";

  const avatarUrl =
    metadata.profile_avatar_url ||
    metadata.avatar_url ||
    metadata.picture ||
    savedProfile.avatar ||
    "";

  const avatar = button.querySelector(".avatar");
  const nameElement = button.querySelector(".profile-copy strong");
  const planElement = button.querySelector(".profile-copy small");

  nameElement.textContent = name;
  planElement.textContent = "Free · Без подписки";

  avatar.replaceChildren();

  if (
    typeof avatarUrl === "string" &&
    (avatarUrl.startsWith("https://") ||
     avatarUrl.startsWith("data:image/"))
  ) {
    const img = document.createElement("img");
    img.src = avatarUrl;
    img.alt = "Фото профиля";
    avatar.appendChild(img);
  } else {
    avatar.textContent = name.trim().charAt(0).toLocaleUpperCase("ru-RU") || "U";
  }
}
  
  const go = (page) => {
    if (!pageNames[page]||page==='gallery'&&!normalGallery) return;
    $$(".page").forEach(el=>el.classList.toggle("active-page",el.id===`page-${page}`));
    $$(".nav-item").forEach(el=>el.classList.toggle("active",el.dataset.page===page));
    $("#pageCrumb").textContent=pageNames[page];
    $("#sidebar").classList.remove("sidebar-open");
    window.scrollTo({top:0,behavior:"smooth"});
    if(sharedRequested&&workspaceClient&&["projects","tasks"].includes(page)&&!workspaceBusy)void loadProjectsAndTasks();
  };
  $$("[data-page]").forEach(btn=>btn.addEventListener("click",()=>go(btn.dataset.page)));
  $("#menuToggle").addEventListener("click",()=>$("#sidebar").classList.toggle("sidebar-open"));
  document.addEventListener("click",e=>{if(window.innerWidth<=760 && $("#sidebar").classList.contains("sidebar-open") && !$("#sidebar").contains(e.target) && !$("#menuToggle").contains(e.target))$("#sidebar").classList.remove("sidebar-open");});
  const currentChat = () => chats.find(c=>c.id===activeChatId);
    const modelName = () => modelLabels[$("#modelSelect").value] || "Выбери модель";
    const renderHistory = () => {
    const list = $("#historyList");
    list.innerHTML = "";

    const oldToggle=$("#chatArchiveToggle");
    if(chatSettingsModule&&chatProfiles){let toggle=oldToggle;if(!toggle){toggle=document.createElement("button");toggle.id="chatArchiveToggle";toggle.type="button";toggle.className="outline-btn";list.before(toggle);toggle.addEventListener("click",()=>{showArchivedChats=!showArchivedChats;renderHistory();});}toggle.textContent=showArchivedChats?"Скрыть архив":"Показать архив";}else oldToggle?.remove();
    const visible=sharedRequested&&chatSettingsModule&&chatProfiles?chatSettingsModule.historyOrder(chats,chatProfiles,showArchivedChats):sharedRequested?chats:chats.slice(0,12);
    visible.forEach(c => {
      const row = document.createElement("div");
      row.className = "history-row";

      const openButton = document.createElement("button");
      openButton.type = "button";
      openButton.className =
        "history-item" + (c.id === activeChatId ? " selected" : "");
      openButton.innerHTML = "<span>◌</span><em></em>";
      const profile=chatProfiles?.get(c.id);
      $("em", openButton).textContent = (profile?.pinned?"📌 ":"")+(c.title || "Новый чат")+(profile?.archived?" (архив)":"");

      openButton.addEventListener("click", async () => {
        if (chatSending) { toast("Дождись ответа."); return; }
        if(sharedRequested){await openSharedChat(c.id);return;}
        chatResearch.clear();
        activeChatId = c.id;
        renderChat();
        renderHistory();
        go("chat");
      });

      const deleteButton = document.createElement("button");
      deleteButton.type = "button";
      deleteButton.className = "delete-history-chat";
      deleteButton.textContent = "×";
      deleteButton.title = "Удалить чат";
      deleteButton.setAttribute("aria-label", "Удалить чат");

      deleteButton.addEventListener("click", async () => {
        if (multiSending || multiOpening || chatSending) { toast("Дождись завершения ответов."); return; }
        const confirmed = confirm(
          `Удалить чат «${c.title || "Новый чат"}»?\n\nЭто действие нельзя отменить.`
        );

        if (!confirmed) return;
        if(sharedRequested){
          if(!sharedSync){toast('Общая история недоступна.');return;}
          try{const r=await sharedSync.remove(c.id,c.revision,true);await reloadSharedHistory();toast(r.state==='deleted'?'Чат удалён с сервера.':r.state==='deleting'?'Удаление продолжается; можно проверить снова.':'Удаление не подтверждено сервером.');}catch{toast('Удаление не подтверждено сервером.');}return;
        }

        try { await attachmentsUI.removeChatFiles(currentUser.id, "chat", c.id); }
        catch (error) { toast(error.message); return; }

        const { error } = await supabase
          .from("ai_chats")
          .delete()
          .eq("id", c.id)
          .eq("user_id", currentUser.id);

        if (error) {
          console.error("Ошибка удаления чата:", error);
          toast("Не удалось удалить чат.");
          return;
        }

        chats = chats.filter(chat => chat.id !== c.id);

        if (activeChatId === c.id) {
          activeChatId = null;
          renderChat();
        }

        renderHistory();
        toast("Чат удалён.");
      });

      row.appendChild(openButton);
      row.appendChild(deleteButton);
      list.appendChild(row);
    });

    if (!visible.length) {
      const p = document.createElement("div");
      p.style.cssText =
        "color:#686b7e;font-size:11px;padding:8px 10px";
      p.textContent = "Твои чаты появятся здесь";
      list.appendChild(p);
    }
  };

  function renderProjectAttachment(){
    if(!sharedRequested)return;let bar=$("#chatProjectAttachment");if(!bar){bar=document.createElement("div");bar.id="chatProjectAttachment";bar.className="workflow-status workspace-toolbar";$("#chatForm").before(bar);}
    bar.replaceChildren();
    const add=(name,action,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=name;b.disabled=disabled;b.addEventListener("click",action);bar.append(b);};
    add(chatProject?"Выбрать другой проект":"Прикрепить проект",()=>chooseChatProject(),chatSending||!sharedSync||!workspaceClient);
    if(chatProject){const label=document.createElement("span");label.textContent="Проект: "+chatProject.name+" · версия "+chatProject.revision+(chatProject.selection?" · выбранные материалы, память: "+chatProject.selection.memoryIds.length:"")+(chatProject.fileIds?.length?" · файлов: "+chatProject.fileIds.length:"");bar.append(label);add("Убрать",()=>{chatProject=null;renderProjectAttachment();},chatSending);}
  }

  function setupProjectSelectionPanel({select,rows,revision,transport,capability}){
    if(!capability?.enabled||!select)return null;
    const root=$("#dialogFields"),panel=document.createElement("section");panel.className="project-selection-panel";root.append(panel);
    const mode=document.createElement("label"),custom=document.createElement("input");custom.type="checkbox";mode.append(custom,document.createTextNode(" Выбрать отдельные материалы проекта"));panel.append(mode);
    const box=document.createElement("div");panel.append(box);let generation=0,loading=false,failed=false,fieldChecks=[],taskChecks=[],memoryChecks=[];
    const alive=g=>$("#appDialog").open&&root.contains(panel)&&sharedSync===transport&&generation===g;
    function option(text,value,kind){const label=document.createElement("label"),check=document.createElement("input");check.type="checkbox";check.value=value;check.checked=kind==="field"&&value==="description";label.append(check,document.createTextNode(" "+text));return {label,check};}
    async function render(){
      const g=++generation;box.replaceChildren();loading=false;failed=false;fieldChecks=[];taskChecks=[];memoryChecks=[];
      if(!custom.checked)return;
      const p=rows.find(x=>x.id===select.value);if(!p){failed=true;return;}
      const heading=document.createElement("p");heading.textContent="Выберите только то, что нужно передать моделям. Память не выбирается автоматически.";box.append(heading);
      for(const [key,name] of [["description","Описание"],["notes","Заметки"],["instructions","Инструкции для ИИ"]]){const v=option(name+" ("+Array.from(p[key]||"").length+" симв.)",key,"field");box.append(v.label);fieldChecks.push(v.check);}
      const list=tasks.filter(t=>t.project_id===p.id);if(list.length){const h=document.createElement("strong");h.textContent="Задачи";box.append(h);for(const t of list){const v=option(t.title,t.id,"task");box.append(v.label);taskChecks.push(v.check);}}
      if(!capability.memoryEnabled)return;
      const status=document.createElement("p");status.textContent="Загружаем память проекта…";box.append(status);loading=true;
      try{const r=await transport.memoryRead(p.id);if(!alive(g))return;if(r?.state!=="ready"||r.projectId!==p.id||r.revision!==revision||!Array.isArray(r.memories)||r.memories.length>100||r.memories.some(m=>typeof m?.title!=="string"||typeof m.id!=="string")){failed=true;status.textContent="Версия памяти изменилась. Закрой и заново выбери проект.";return;}
        status.textContent=r.memories.length?"Память проекта (только явно выбранные записи)":"Память пока пуста.";
        for(const m of r.memories){const v=option(m.title,m.id,"memory");box.append(v.label);memoryChecks.push(v.check);}
      }catch{if(alive(g)){failed=true;status.textContent="Память не подтверждена. Обнови проект.";}}finally{if(alive(g))loading=false;}
    }
    custom.addEventListener("change",()=>void render());select.addEventListener("change",()=>void render());
    return {getSelection(){if(!custom.checked)return null;if(loading||failed)return undefined;const selection={fields:fieldChecks.filter(v=>v.checked).map(v=>v.value),taskIds:taskChecks.filter(v=>v.checked).map(v=>v.value),memoryIds:memoryChecks.filter(v=>v.checked).map(v=>v.value)};if(!selection.fields.length&&!selection.taskIds.length&&!selection.memoryIds.length||selection.taskIds.length>100||selection.memoryIds.length>50)return undefined;return selection;}};
  }
  function setupProjectFileSelectionPanel({select,rows,revision,transport,enabled}){
    if(!enabled||!select)return null;
    const root=$("#dialogFields"),panel=document.createElement("section"),label=document.createElement("label"),toggle=document.createElement("input"),box=document.createElement("div");toggle.type="checkbox";label.append(toggle,document.createTextNode(" Прикрепить выбранные файлы проекта"));panel.append(label,box);root.append(panel);let generation=0,loading=false,failed=false,checks=[];
    async function render(){const g=++generation;box.replaceChildren();checks=[];failed=false;loading=false;if(!toggle.checked)return;const p=rows.find(x=>x.id===select.value);if(!p){failed=true;return;}loading=true;const status=document.createElement("p");status.textContent="Проверяем файлы…";box.append(status);const alive=()=>$("#appDialog").open&&root.contains(panel)&&sharedSync===transport&&generation===g;
      try{const r=await transport.fileRead(p.id);if(!alive())return;if(r?.state!=="ready"||r.projectId!==p.id||r.revision!==revision||!Array.isArray(r.files)||r.files.length>100){failed=true;status.textContent="Версия проекта изменилась. Выбери заново.";return;}status.textContent="Копии выбранных файлов останутся в переписке, даже если исходник удалить из проекта. Они передаются модели, не поиску.";
       for(const f of r.files){if(typeof f.id!=="string"||typeof f.name!=="string"||!Number.isSafeInteger(f.bytes)||f.bytes<1||f.bytes>10485760){failed=true;return;}const l=document.createElement("label"),c=document.createElement("input");c.type="checkbox";c.value=f.id;c.disabled=f.mime==="image/gif";l.append(c,document.createTextNode(" "+f.name+" · "+Math.ceil(f.bytes/1024)+" КБ"+(c.disabled?" (не поддерживается моделью)":"")));box.append(l);checks.push({check:c,bytes:f.bytes});}
      }catch{if(alive()){failed=true;status.textContent="Файлы не подтверждены.";}}finally{if(alive())loading=false;}}
    toggle.addEventListener("change",()=>void render());select.addEventListener("change",()=>void render());
    return {getIds(){if(!toggle.checked)return [];if(loading||failed)return undefined;const selected=checks.filter(x=>x.check.checked);if(selected.length<1||selected.length>4||selected.reduce((sum,x)=>sum+x.bytes,0)>20971520)return undefined;return selected.map(x=>x.check.value);}};
  }
  async function chooseChatProject(preselected=null){
    if(chatSending||!sharedSync||!workspaceClient)return;const client=sharedSync,owner=currentUser?.id,chat=activeChatId;
    try{if(!await client.projectCapability()){toast("Прикрепление проектов ещё не включено.");return;}const capability=await client.projectSelectionCapability().catch(()=>null),copyCap=await client.copyCapability().catch(()=>null);await loadProjectsAndTasks();
      if(sharedSync!==client||currentUser?.id!==owner||activeChatId!==chat||!workspaceEditable())return;
      const revision=workspaceView.revision,rows=projects.slice();
      if(!rows.length){toast("Сначала создай проект.");return;}
      if(preselected!==null&&!rows.some(p=>p.id===preselected)){toast("Проект больше недоступен.");return;}
      let picker=null,filePicker=null;openDialog("Прикрепить проект","По умолчанию модель получит описание, заметки, инструкции и задачи без памяти. Для большого проекта можно явно выбрать материалы. В интернет-поиск попадёт только запрос.","Прикрепить",()=>{
        if(sharedSync!==client||currentUser?.id!==owner||activeChatId!==chat||!workspaceEditable()||workspaceView.revision!==revision){toast("Проекты изменились. Выбери актуальную версию заново.");return false;}
        const p=rows.find(p=>p.id===$("#chatProjectChoose")?.value);if(!p)return false;const selection=picker?picker.getSelection():null;if(selection===undefined){toast("Выбери материалы и дождись подтверждения памяти.");return false;}const fileIds=filePicker?filePicker.getIds():[];if(fileIds===undefined){toast('Выбери от одного до четырёх подтверждённых файлов.');return false;}chatProject={id:p.id,name:p.name,revision,owner,selection,fileIds};renderProjectAttachment();return true;
      },[{id:"chatProjectChoose",label:"Проект",value:preselected||rows[0].id,options:rows.map(p=>({value:p.id,label:p.name+(p.archived?" (архив)":"")}))}]);picker=setupProjectSelectionPanel({select:$("#chatProjectChoose"),rows,revision,transport:client,capability});filePicker=setupProjectFileSelectionPanel({select:$("#chatProjectChoose"),rows,revision,transport:client,enabled:copyCap?.ordinary===true});
    }catch{toast("Не удалось подтвердить доступ к проектам.");}
  }
  async function showLinkedProjectChats(p){
    const client=sharedSync,owner=currentUser?.id;if(!client||!workspaceEditable())return;
    try{const rows=await client.projectChats(p.id);if(client!==sharedSync||owner!==currentUser?.id||!projects.some(x=>x.id===p.id))return;
      if(!rows.length){openDialog("Чаты проекта","К этому проекту пока не привязаны чаты.","Закрыть",()=>{});return;}
      openDialog("Чаты проекта","Открой связанную переписку. Исторический контекст сохраняет версию проекта на момент отправки.","Открыть",async()=>{
        if(client!==sharedSync||owner!==currentUser?.id)return false;const id=$("#projectLinkedChat")?.value;if(!rows.some(c=>c.id===id))return false;await openSharedChat(id);return true;
      },[{id:"projectLinkedChat",label:"Переписка",value:rows[0].id,options:rows.map(c=>({value:c.id,label:c.title}))}]);
    }catch{toast("Связанные переписки пока недоступны.");}
  }

  function renderMultiProjectAttachment(){
    if(!sharedRequested)return;let bar=$("#multiProjectAttachment");if(!bar){bar=document.createElement("div");bar.id="multiProjectAttachment";bar.className="workflow-status workspace-toolbar";$("#multiChatForm").before(bar);}
    bar.replaceChildren();
    const add=(name,action,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=name;b.disabled=disabled;b.addEventListener("click",action);bar.append(b);};
    add(multiProject?"Выбрать другой проект":"Прикрепить проект",()=>chooseMultiProject(),multiSending||multiOpening||!sharedMultiCaps?.nativeProject||!workspaceClient);
    if(MULTI_MEMORY_UI_CANDIDATE&&multiMemoryModule&&nativeMultiState&&!nativeMultiState.legacy&&nativeMultiState.round?.id)add("Память участников",()=>showMultiMemory(nativeMultiState),multiSending||multiOpening);
    if(multiProject){const label=document.createElement("span");label.textContent="Проект: "+multiProject.name+" · версия "+multiProject.revision+(multiProject.selection?" · выбранные материалы, память: "+multiProject.selection.memoryIds.length:"");bar.append(label);add("Убрать",()=>{multiProject=null;renderMultiProjectAttachment();},multiSending||multiOpening);}
  }
  const multiMemoryScope=current=>({chatId:current.chatId,branchId:current.branchId,roundId:current.round?.id});
  async function changeMultiMemory(current,view,action,value){
    if(!MULTI_MEMORY_UI_CANDIDATE||multiSending||multiOpening||nativeMultiState!==current||!current.round?.id)return false;
    const transport=sharedSync,owner=currentUser?.id,scope=multiMemoryScope(current),alive=()=>sharedSync===transport&&currentUser?.id===owner&&nativeMultiState===current&&current.round?.id===scope.roundId;
    multiSending=true;renderMultiProjectAttachment();
    try{const state=await multiMemoryModule.saveMultiMemory(transport,scope,view,action,value,crypto.randomUUID());if(alive())toast(["saved","replayed"].includes(state)?"Память сохранена.":state==="round_pending"?"Дождись завершения раунда.":state==="conflict"?"Память изменилась на другом устройстве. Проверь актуальные записи.":"Изменение не сохранено.");}
    catch{if(alive())toast("Операция не подтверждена. Проверь память перед повтором.");}
    finally{if(alive()){multiSending=false;renderMultiProjectAttachment();queueMicrotask(()=>{if(alive()&&!$("#appDialog").open)void showMultiMemory(current);});}}
    return true;
  }
  function editMultiMemory(current,view,note=null){
    if(nativeMultiState!==current||multiSending||view.roundPending||$("#appDialog").open)return;
    const kinds=chatSettingsModule.CHAT_NOTE_KINDS,scopeOptions=[{value:"shared",label:"Общая память"},...view.participants.map(p=>({value:p.id,label:"Только "+(p.name||p.id)}))];
    const initial=note?(note.visibility==="shared"?"shared":note.participantId):"shared",options=note?scopeOptions.filter(x=>x.value===initial):scopeOptions;
    if(!options.length){toast("Этот участник больше не входит в раунд. Запись можно удалить.");return;}
    openDialog(note?"Редактировать память":"Новая запись памяти","Личная запись передаётся только выбранному участнику. Общая доступна участникам согласно настройкам истории.","Сохранить",()=>{
      const selected=$("#multiNoteScope").value;
      return changeMultiMemory(current,view,"upsert",{id:note?.id||crypto.randomUUID(),visibility:selected==="shared"?"shared":"private",participantId:selected==="shared"?null:selected,kind:$("#multiNoteKind").value,content:$("#multiNoteContent").value,pinned:$("#multiNotePinned").value==="yes",enabled:$("#multiNoteEnabled").value==="yes"});
    },[{id:"multiNoteScope",label:"Кому доступна запись",value:initial,options},{id:"multiNoteKind",label:"Тип",value:note?.kind||"fact",options:Object.entries(kinds).map(([value,label])=>({value,label}))},{id:"multiNoteContent",label:"Содержание (до 1000 байт)",value:note?.content||"",multiline:true,maxLength:1000},{id:"multiNotePinned",label:"Закрепление",value:note?.pinned?"yes":"no",options:[{value:"no",label:"Не закреплять"},{value:"yes",label:"Закрепить"}]},{id:"multiNoteEnabled",label:"Использование в ответах",value:view.contextReady&&note?.enabled?"yes":"no",options:[{value:"no",label:"Только хранить"},...(view.contextReady?[{value:"yes",label:"Включить в контекст"}]:[])]}]);
  }
  async function showMultiMemory(current){
    if(!MULTI_MEMORY_UI_CANDIDATE||!multiMemoryModule||!chatSettingsModule||!current||current.legacy||!current.round?.id||nativeMultiState!==current||multiSending||multiOpening||$("#appDialog").open)return;
    const transport=sharedSync,owner=currentUser?.id,scope=multiMemoryScope(current),dialog=$("#appDialog"),alive=()=>sharedSync===transport&&currentUser?.id===owner&&nativeMultiState===current&&current.round?.id===scope.roundId&&!multiSending&&!multiOpening;
    try{const view=await multiMemoryModule.readMultiMemory(transport,scope);if(!alive()||dialog.open)return;if(!view){toast("Память участников пока недоступна.");return;}
      openDialog("Память участников Мульти-ИИ","Отдельная память каждого участника хранится в этой ветви. Личные записи других участников не передаются.","Закрыть",()=>{});
      const root=$("#dialogFields"),line=document.createElement("p");line.textContent=view.roundPending?"Раунд не завершён: редактирование закрыто.":view.contextReady?"Можно явно включить запись в контекст.":"Пока записи только сохраняются; использование в ответах выключено.";root.append(line);
      const add=(parent,label,fn,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=label;b.disabled=disabled;b.addEventListener("click",()=>{if(alive()&&dialog.open)fn();});parent.append(b);};
      const closeThen=fn=>{dialog.close();fn();};
      add(root,"Добавить запись",()=>closeThen(()=>editMultiMemory(current,view)),view.roundPending||view.notes.length>=100);
      for(const note of view.notes){const row=document.createElement("section"),title=document.createElement("strong"),body=document.createElement("p"),model=view.participants.find(p=>p.id===note.participantId);title.textContent=(note.pinned?"📌 ":"")+(note.visibility==="shared"?"Общая":"Только "+(model?.name||note.participantId))+" · "+chatSettingsModule.CHAT_NOTE_KINDS[note.kind]+(note.enabled?" · включена":" · сохранена");body.textContent=note.content;row.append(title,body);root.append(row);add(row,"Изменить",()=>closeThen(()=>editMultiMemory(current,view,note)),view.roundPending||note.visibility==="private"&&!model);add(row,"Удалить",()=>{if(confirm("Удалить запись памяти с сервера?"))closeThen(()=>changeMultiMemory(current,view,"delete",{id:note.id}));},view.roundPending);}
    }catch{if(alive())toast("Память участников не подтверждена сервером.");}
  }
  async function chooseMultiProject(preselected=null){
    if(multiSending||multiOpening||!sharedMulti||!workspaceClient||!sharedMultiCaps?.nativeProject){toast("Проекты Мульти-ИИ пока недоступны.");return;}const client=sharedMulti,owner=currentUser?.id,chat=nativeMultiState;
    try{const transport=sharedSync,capability=await transport.projectSelectionCapability().catch(()=>null),copyCap=await transport.copyCapability().catch(()=>null);await loadProjectsAndTasks();if(sharedMulti!==client||currentUser?.id!==owner||nativeMultiState!==chat||!workspaceEditable())return;
      const revision=workspaceView.revision,rows=projects.slice();if(!rows.length){toast("Сначала создай проект.");return;}
      if(preselected!==null&&!rows.some(p=>p.id===preselected)){toast("Проект недоступен.");return;}
      let picker=null,filePicker=null;openDialog("Проект Мульти-ИИ","Выбранные модели получат сохранённый контекст; память передаётся только при отдельном выборе. Интернет-поиск получит только текст запроса.","Прикрепить",()=>{
        if(sharedMulti!==client||currentUser?.id!==owner||nativeMultiState!==chat||!workspaceEditable()||workspaceView.revision!==revision){toast("Проекты изменились. Выбери заново.");return false;}
        const p=rows.find(p=>p.id===$("#multiProjectChoose")?.value);if(!p)return false;const selection=picker?picker.getSelection():null;if(selection===undefined){toast("Выбери материалы и дождись подтверждения памяти.");return false;}const fileIds=filePicker?filePicker.getIds():[];if(fileIds===undefined){toast('Выбери подтверждённые файлы.');return false;}multiProject={id:p.id,name:p.name,revision,owner,selection,fileIds};renderMultiProjectAttachment();return true;
      },[{id:"multiProjectChoose",label:"Проект",value:preselected||rows[0].id,options:rows.map(p=>({value:p.id,label:p.name+(p.archived?" (архив)":"")}))}]);picker=setupProjectSelectionPanel({select:$("#multiProjectChoose"),rows,revision,transport,capability});filePicker=setupProjectFileSelectionPanel({select:$("#multiProjectChoose"),rows,revision,transport,enabled:copyCap?.multi===true});
    }catch{toast("Не удалось подтвердить проекты.");}
  }
  async function showLinkedNativeProjectChats(p){
    const client=sharedSync,owner=currentUser?.id;if(!client||!workspaceEditable()||!sharedMulti)return;
    try{const rows=await client.nativeProjectChats(p.id);if(client!==sharedSync||owner!==currentUser?.id||!projects.some(x=>x.id===p.id))return;
      if(!rows.length){openDialog("Мульти-ИИ проекта","Связанных обсуждений пока нет.","Закрыть",()=>{});return;}
      openDialog("Мульти-ИИ проекта","Открой связанное обсуждение.","Открыть",async()=>{
        if(client!==sharedSync||owner!==currentUser?.id)return false;const key=$("#projectLinkedMulti")?.value,selected=rows.find(x=>x.chatId+":"+x.branchId===key);if(!selected)return false;
        await loadSharedMultiList();if(client!==sharedSync||owner!==currentUser?.id)return false;
        const row=sharedMultiRows.find(x=>!x.legacy&&x.chat_id===selected.chatId&&x.branch_id===selected.branchId);if(!row){toast("Обсуждение недоступно.");return false;}
        go("multi");await openSharedMulti(row);return true;
      },[{id:"projectLinkedMulti",label:"Обсуждение",value:rows[0].chatId+":"+rows[0].branchId,options:rows.map(c=>({value:c.chatId+":"+c.branchId,label:c.title||"Новый диалог"}))}]);
    }catch{toast("Связанные обсуждения пока недоступны.");}
  }
  function renderCanonicalProjectCard(card,container){
    const s=card.snapshot,p=s.project,details=document.createElement("details");details.className="research-panel project-context-card";
    const title=document.createElement("summary");title.textContent="Проект: "+p.name+" · сохранённая версия "+s.workspaceRevision;details.append(title);
    for(const [label,value] of [["Описание",p.description],["Заметки",p.notes],["Инструкции",p.instructions]])if(value){const line=document.createElement("p");line.textContent=label+": "+value;details.append(line);}
    for(const t of s.tasks){const line=document.createElement("p");line.textContent=(t.done?"✓ ":"○ ")+t.title+(t.deadline?" · "+t.deadline:"")+" · приоритет "+t.priority+(t.description?"\n"+t.description:"");details.append(line);}
    for(const m of s.memories??[]){const node=document.createElement("p");node.textContent="Память: "+m.title+"\n"+m.content;details.append(node);}if(s.version===4){const label=document.createElement("small");label.textContent="Переданы только выбранные материалы";details.append(label);}
    container.append(details);
  }
  const renderChat = () => {
    renderProjectAttachment();renderChatSettings();
    const c=currentChat(); const box=$("#messages");box.innerHTML="";
    if(c?.branchRequired){$("#welcomeCard").style.display="none";$("#suggestions").style.display="none";const info=document.createElement("p");info.textContent="Эта переписка содержит ветви. Общий список сообщений отключён, чтобы не смешивать ветви.";box.append(info);if(BRANCH_PICKER_CANDIDATE&&branchPickerModule){const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent="Выбрать ветвь";b.disabled=chatSending;b.addEventListener("click",()=>showChatBranches(c));box.append(b);}return;}
    $("#welcomeCard").style.display=c&&c.messages.length?"none":"flex";
    $("#suggestions").style.display=c&&c.messages.length?"none":"grid";
    if(c) c.messages.forEach(m=>{
      const row=document.createElement("div");row.className="message "+(m.role==="user"?"user":"assistant");
      const av=document.createElement("div");av.className="message-avatar";av.textContent=m.role==="user"?"D":"✳";
      const content=document.createElement("div");
content.className="message-content";
content.textContent=m.projectCard?.text ?? m.content ?? m.text ?? "";
      if(m.projectCard)renderCanonicalProjectCard(m.projectCard,content);
      researchUI?.renderAnswer(m,content);
      if(m.role!=="user"){const small=document.createElement("small");small.textContent=m.model||modelName();content.appendChild(small);}
      attachmentsUI.renderSaved(m.attachments, content);
      row.append(av,content);box.appendChild(row);
    });
    if(sharedRequested&&c)renderSharedPending(c,box);
    box.scrollTop=box.scrollHeight;
    const pending = c?.messages.findLast(m=>m.role==="user");
    if(!sharedRequested&&pending?.research_job_id&&!c.messages.some(m=>m.role==="assistant"&&m.research_job_id===pending.research_job_id))chatResearch.offerResume(pending.research_job_id,(_,newAnswer)=>resumeChatResearch(c,pending,newAnswer));
  };
  const persistChats=()=>{renderHistory();};
  async function reloadSharedHistory(){
    if(!sharedSync)throw Error('Shared history unavailable');
    const before=new Map(chats.map(c=>[c.id,c])),rows=await sharedSync.listAll();
    chats=rows.filter(r=>r.state!=='deleted').map(r=>{
      if(r.state==='deleting')return {...r,title:'Удаление…',messages:[]};
      const old=before.get(r.id);return {...r,branchRequired:old?.branchRequired===true,messages:old?.revision===r.revision&&old.state==='active'&&!old.branchRequired?old.messages:[]};
    }).sort((a,b)=>(Date.parse(b.updated_at)||0)-(Date.parse(a.updated_at)||0));
    if(activeChatId&&!chats.some(c=>c.id===activeChatId&&c.state==='active'))activeChatId=null;
    chatProfiles=null;
    if(CHAT_PROFILE_CANDIDATE&&chatSettingsModule){const transport=sharedSync,owner=currentUser?.id,rows=chats;try{const result=await chatSettingsModule.readChatProfiles(transport,rows);if(sharedSync===transport&&currentUser?.id===owner&&chats===rows)chatProfiles=result;}catch{}}
    renderHistory();renderChat();
  }
  async function applySharedDetail(id){
    const c=chats.find(x=>x.id===id);if(!c||c.state!=='active')throw Error('Shared chat unavailable');
    const r=await sharedSync.read(id,c.revision);
    if(r?.state==='branch_required'){if(!chats.includes(c)||c.revision!==r.revision)throw Error('Shared chat changed');c.branchRequired=true;c.messages=[];activeChatId=id;renderChat();renderHistory();go('chat');return;}
    if(!['ready','empty'].includes(r.state))throw Error(r.state);
    if(!chats.includes(c)||c.revision!==r.revision)throw Error('Shared chat changed');
    Object.assign(c,r.chat,{messages:r.messages.map(m=>({...m,model:modelLabels[c.model]||c.model}))});
    const [turn,batch,cards]=await Promise.allSettled([sharedSync.pendingTurn(id),sharedSync.uploadForChat(id),sharedSync.projectCards(id,r.messages)]);
    if(!chats.includes(c)||c.revision!==r.revision)throw Error('Shared chat changed');
    if(cards.status==='fulfilled')c.messages=c.messages.map(m=>({...m,projectCard:cards.value.get(m.id)||null}));
    c.pendingTurn=turn.status==='fulfilled'&&turn.value.state!=='not_found'?turn.value:null;
    c.uploadBatch=batch.status==='fulfilled'&&batch.value.state!=='not_found'?batch.value:null;
    c.pendingUnavailable=turn.status==='rejected'||batch.status==='rejected';
    activeChatId=id;renderChat();renderHistory();go('chat');
  }
  async function openSharedChat(id){
    if(!sharedSync){toast('Общая история недоступна.');return;}
    chatSending=true;try{chatProject=null;chatResearch.clear();await reloadSharedHistory();if(chats.find(c=>c.id===id)?.state==='deleting'){toast('Удаление продолжается.');return;}await applySharedDetail(id);}catch{toast('Не удалось открыть актуальную переписку. Обнови список.');}finally{chatSending=false;renderChat();}
  }
  function renderChatSettings(){
    if(!sharedRequested||!chatSettingsModule)return;
    let bar=$("#chatSettingsBar");if(!bar){bar=document.createElement("div");bar.id="chatSettingsBar";bar.className="workflow-status workspace-toolbar";$("#chatForm").before(bar);}bar.replaceChildren();
    const c=currentChat();if(!c||c.state!=="active")return;
    const profile=chatProfiles?.get(c.id),ready=profile?.revision===c.revision;
    const btn=(label,fn)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=label;b.disabled=chatSending||chatSettingsBusy;b.addEventListener("click",fn);bar.append(b);};
    if(CHAT_PROFILE_CANDIDATE&&ready){
      btn(profile.pinned?"Открепить":"Закрепить",()=>changeChatSetting(c,"profile","pin",!profile.pinned));
      btn(profile.archived?"Вернуть из архива":"В архив",()=>changeChatSetting(c,"profile","archive",!profile.archived));
      btn("Инструкции",()=>{if($("#appDialog").open)return;openDialog("Инструкции чата",profile.instructionsDispatchReady?"Инструкции хранятся в облаке и входят в контекст модели.":"Инструкции сохранены в облаке. Передача модели пока не подключена.","Сохранить",()=>changeChatSetting(c,"profile","instructions",$("#chatSystemInstructions").value),[{id:"chatSystemInstructions",label:"Системные инструкции",value:profile.systemInstructions,multiline:true,maxLength:6000}]);});
    }
    if(CHAT_MEMORY_CANDIDATE&&!c.branchRequired)btn("Память чата",()=>showChatMemory(c));
    if(BRANCH_WRITE_UI_CANDIDATE&&BRANCH_PICKER_CANDIDATE&&!c.branchRequired)btn("Ветвление",()=>showChatBranches(c));
  }
  async function changeChatSetting(c,type,action,value){
    if(chatSending||chatSettingsBusy||!sharedSync||!chatSettingsModule||c!==currentChat()||c.state!=="active")return false;
    const transport=sharedSync,owner=currentUser?.id,id=c.id,live=()=>sharedSync===transport&&currentUser?.id===owner;
    chatSettingsBusy=true;chatSending=true;renderChatSettings();let ok=false;
    try{
      const request=crypto.randomUUID();
      const state=type==="profile"?await chatSettingsModule.saveChatProfile(transport,c,action,value,request):await chatSettingsModule.saveChatMemory(transport,c,action,value,request);
      if(!live())return false;
      ok=["saved","replayed"].includes(state);toast(ok?"Изменение сохранено на сервере.":state==="conflict"?"Чат изменился на другом устройстве. Проверь актуальные данные.":state==="turn_pending"?"Дождись завершения ответа.":"Изменение не сохранено.");
    }catch{if(live())toast("Операция не подтверждена. Проверь данные перед повторным действием.");}
    finally{if(live()){try{await reloadSharedHistory();if(live()&&activeChatId===id&&currentChat()?.state==="active")await applySharedDetail(id);}catch{if(live()){chatProfiles=null;renderHistory();toast("Обнови историю перед новым действием.");}}finally{if(live()){chatSending=false;chatSettingsBusy=false;renderChatSettings();}}}}
    // Close the original input even after a conflict: never repeat an old revision automatically.
    return true;
  }
  function editChatMemory(c,note=null){
    if($("#appDialog").open||chatSending||c!==currentChat())return;
    const kinds=chatSettingsModule.CHAT_NOTE_KINDS;
    openDialog(note?"Изменить запись":"Новая запись памяти","Память приватная. Автоматическое резюме и платные запросы здесь не выполняются.","Сохранить",()=>changeChatSetting(c,"memory","upsert",{id:note?.id||crypto.randomUUID(),kind:$("#chatNoteKind").value,content:$("#chatNoteContent").value,pinned:$("#chatNotePinned").value==="yes"}),[
      {id:"chatNoteKind",label:"Тип",value:note?.kind||"fact",options:Object.entries(kinds).map(([value,label])=>({value,label}))},
      {id:"chatNoteContent",label:"Содержание (до 1000 байт)",value:note?.content||"",multiline:true,maxLength:1000},
      {id:"chatNotePinned",label:"Закрепление",value:note?.pinned?"yes":"no",options:[{value:"no",label:"Не закреплять"},{value:"yes",label:"Закрепить"}]}]);
  }
  async function showChatMemory(c){
    if(chatSending||chatSettingsBusy||!sharedSync||c!==currentChat()||$("#appDialog").open)return;
    const transport=sharedSync,owner=currentUser?.id,revision=c.revision,dialog=$("#appDialog"),alive=()=>sharedSync===transport&&currentUser?.id===owner&&currentChat()===c&&c.revision===revision&&!chatSending;
    try{
      const view=await chatSettingsModule.readChatMemory(transport,c);if(!alive()||dialog.open)return;
      if(!view){toast("Память чата ещё не включена.");return;}
      openDialog("Память чата","Записи синхронизируются между устройствами. Контекст не активируется без проверки бюджета, истории и серверного разрешения.","Закрыть",()=>{});
      const root=$("#dialogFields"),line=document.createElement("p");line.textContent=view.contextReady&&view.linearProven?(view.contextEnabled?"Контекст активен.":"Контекст выключен."):"Использование памяти в ответах пока недоступно.";root.append(line);
      const add=(parent,label,fn,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=label;b.disabled=disabled;b.addEventListener("click",()=>{if(alive()&&dialog.open)fn();});parent.append(b);};
      const closeThen=fn=>{dialog.close();fn();};
      add(root,"Добавить запись",()=>closeThen(()=>editChatMemory(c)),view.notes.length>=100);
      if(view.contextEnabled||view.contextReady&&view.linearProven)add(root,view.contextEnabled?"Отключить контекст":"Включить контекст",()=>{if(confirm(view.contextEnabled?"Отключить использование памяти?":"Разрешить использовать эту память в контексте будущих ответов?"))closeThen(()=>changeChatSetting(c,"memory",view.contextEnabled?"disable":"enable",null));});
      for(const note of view.notes){const row=document.createElement("section"),title=document.createElement("strong"),body=document.createElement("p");title.textContent=(note.pinned?"📌 ":"")+chatSettingsModule.CHAT_NOTE_KINDS[note.kind];body.textContent=note.content;row.append(title,body);root.append(row);add(row,"Изменить",()=>closeThen(()=>editChatMemory(c,note)));add(row,"Удалить",()=>{if(confirm("Удалить запись памяти с сервера?"))closeThen(()=>changeChatSetting(c,"memory","delete",{id:note.id}));});}
    }catch{if(alive())toast("Память не подтверждена сервером. Обнови чат.");}
  }
  async function branchAction(chat,fn){
    if(!BRANCH_WRITE_UI_CANDIDATE||chat!==currentChat()||chatSending||chatSettingsBusy)return;
    const transport=sharedSync,owner=currentUser?.id,id=chat.id,alive=()=>sharedSync===transport&&currentUser?.id===owner;
    if($("#appDialog").open)$("#appDialog").close();chatSettingsBusy=true;chatSending=true;renderChatSettings();
    try{const state=await fn();if(alive())toast(["saved","replayed","settled","cancelled"].includes(state)?"Операция подтверждена сервером.":state==="insufficient_balance"?"Недостаточно средств. Запрос не отправлен провайдеру.":state==="receipt_unconfirmed"?"Результат не подтверждён. Не повторяй запрос, проверь ветвь.":"Операция не завершена. Проверь актуальную ветвь.");}
    catch{if(alive())toast("Операция не подтверждена. Не отправляй её повторно без проверки.");}
    finally{if(alive()){try{await reloadSharedHistory();if(alive()&&activeChatId===id&&currentChat()?.state==="active")await applySharedDetail(id);}catch{if(alive())toast("Обнови историю перед новым действием.");}finally{if(alive()){chatSending=false;chatSettingsBusy=false;renderChat();}}}}
    if(alive()&&currentChat()?.id===id&&currentChat()?.branchRequired&&!$("#appDialog").open)void showChatBranches(currentChat());
  }
  async function showChatBranches(chat){
    if(!BRANCH_PICKER_CANDIDATE||!branchPickerModule||chat!==currentChat()||chatSending||$("#appDialog").open)return;
    const transport=sharedSync,owner=currentUser?.id,revision=chat.revision,dialog=$("#appDialog"),alive=()=>sharedSync===transport&&currentUser?.id===owner&&currentChat()===chat&&chat.revision===revision&&!chatSending;
    try{const [rows,cap]=await Promise.all([branchPickerModule.listBranches(transport,chat),BRANCH_WRITE_UI_CANDIDATE?branchPickerModule.branchCapability(transport,chat):null]);if(!alive()||dialog.open)return;
      if(!rows?.length){if(cap?.createReady&&!cap.registered&&confirm("Создать основную ветвь? Переписка останется на сервере, но открываться будет через выбор ветвей.")){await branchAction(chat,()=>branchPickerModule.createBranch(transport,chat,{label:"Основная ветвь",branch:crypto.randomUUID(),request:crypto.randomUUID()}));}else toast("Ветви пока недоступны.");return;}
      openDialog("Ветви переписки",cap?.dispatchReady?"Выбор показывает только историю этой ветви. Перед генерацией сервер проверит баланс.":"Выбор показывает только историю выбранной ветви. Отправка и создание ветвей пока закрыты.","Закрыть",()=>{});
      const root=$("#dialogFields"),token=crypto.randomUUID();dialog.dataset.chatBranch=token;const select=document.createElement("select"),box=document.createElement("section"),status=document.createElement("p"),nav=document.createElement("div"),actions=document.createElement("section");select.setAttribute("aria-label","Ветвь переписки");for(const b of rows){const o=document.createElement("option");o.value=b.id;o.textContent="· ".repeat(b.depth)+b.label+" ("+b.messageCount+")";select.append(o);}root.append(select,status,box,nav,actions);
      let epoch=0;const still=()=>alive()&&dialog.open&&dialog.dataset.chatBranch===token&&root.contains(box);
      if(BRANCH_MEMORY_UI_CANDIDATE){const memory=document.createElement("button");memory.type="button";memory.className="outline-btn";memory.textContent="Память выбранной ветви";memory.addEventListener("click",()=>{const branch=rows.find(b=>b.id===select.value);if(!branch||!still())return;dialog.close();void showBranchMemory(chat,branch);});root.insertBefore(memory,status);}
      async function page(after=0){const id=select.value,branch=rows.find(b=>b.id===id);if(!branch||!still())return;const g=++epoch;box.replaceChildren();nav.replaceChildren();actions.replaceChildren();status.textContent="Проверяем ветвь…";
        try{const [r,pending]=await Promise.all([branchPickerModule.readBranchPage(transport,chat,branch,after),BRANCH_WRITE_UI_CANDIDATE?branchPickerModule.branchPending(transport,chat,branch):null]);if(!still()||g!==epoch||select.value!==id)return;status.textContent="Сообщения "+(branch.messageCount?after+1:0)+"–"+(after+r.messages.length)+" из "+branch.messageCount;
          for(const m of r.messages){const row=document.createElement("article"),name=document.createElement("strong"),body=document.createElement("p");name.textContent=m.role==="user"?"Пользователь":"ИИ";body.textContent=m.content;row.append(name,body);if(m.attachmentCount||m.citationCount){const note=document.createElement("small");note.textContent="Вложения: "+m.attachmentCount+" · источники: "+m.citationCount;row.append(note);}if(cap?.createReady&&pending?.state==="not_found"){const fork=document.createElement("button");fork.type="button";fork.className="outline-btn";fork.textContent="Ветка после сообщения";fork.onclick=()=>{if(!still()||g!==epoch)return;const label=prompt("Название новой ветви","Новая ветвь");if(label?.trim())void branchAction(chat,()=>branchPickerModule.createBranch(transport,chat,{parent:branch.id,anchor:m.id,label,branch:crypto.randomUUID(),request:crypto.randomUUID()}));};row.append(fork);if(m.role==="user"&&m.attachmentCount===0&&m.citationCount===0){const variant=document.createElement("button");variant.type="button";variant.className="outline-btn";variant.textContent="Вариант ответа";variant.onclick=()=>{if(!still()||g!==epoch||!confirm("Создать вариант ответа в отдельной ветви без переноса общих заметок? Генерация возможна только при достаточном балансе."))return;const model=$("#modelSelect").value;void branchAction(chat,async()=>{const p=await branchPickerModule.prepareBranchVariant(transport,chat,branch,m.id,{branch:crypto.randomUUID(),createRequest:crypto.randomUUID(),request:crypto.randomUUID(),message:crypto.randomUUID(),label:"Вариант ответа",model,memory:"off"});return p.state==="prepared"?branchPickerModule.dispatchBranch(transport,chat,p.branchId,p.requestId):p.state;});};row.append(variant);}}box.append(row);}
          const button=(label,value)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=label;b.addEventListener("click",()=>void page(value));nav.append(b);};if(after>0)button("Назад",Math.max(0,after-20));if(r.next!==null)button("Далее",r.next);
          const action=(label,fn)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=label;b.onclick=()=>{if(still()&&g===epoch)fn();};actions.append(b);};
          if(pending?.state==="prepared"){const p=document.createElement("p");p.textContent="Есть подготовленный запрос.";actions.append(p);if(cap?.dispatchReady)action("Продолжить запрос",()=>{if(confirm("Проверить баланс и продолжить подготовленный запрос?"))void branchAction(chat,()=>branchPickerModule.dispatchBranch(transport,chat,branch.id,pending.requestId));});action("Отменить запрос",()=>{if(confirm("Отменить подготовленный запрос без повторной отправки?"))void branchAction(chat,()=>branchPickerModule.cancelBranch(transport,chat,branch,pending));});}
          else if(pending&&pending.state!=="not_found"){const p=document.createElement("p");p.textContent=pending.state==="other_branch_pending"?"В другой ветви есть незавершённый запрос.":"Операция не завершена или недоступна. Повторный запуск запрещён.";actions.append(p);action("Проверить",()=>void branchAction(chat,async()=>"receipt_unconfirmed"));}
          else if(cap?.dispatchReady&&pending?.state==="not_found"){const input=document.createElement("textarea");input.placeholder="Сообщение в этой ветви";input.maxLength=12000;actions.append(input);action("Отправить",()=>{const text=input.value;if(!text.trim()||!confirm("Отправить сообщение в выбранную ветвь с проверкой баланса?"))return;const model=$("#modelSelect").value;void branchAction(chat,async()=>{const p=await branchPickerModule.prepareBranchText(transport,chat,branch,{request:crypto.randomUUID(),message:crypto.randomUUID(),model,text});return p.state==="prepared"?branchPickerModule.dispatchBranch(transport,chat,p.branchId,p.requestId):p.state;});});}
        }catch{if(still()&&g===epoch)status.textContent="Ветвь изменилась или недоступна. Закрой и обнови список.";}}
      dialog.addEventListener("close",()=>{if(dialog.dataset.chatBranch===token){delete dialog.dataset.chatBranch;epoch++;box.replaceChildren();}},{once:true});select.addEventListener("change",()=>void page());await page();
    }catch{if(alive())toast("Ветви не подтверждены сервером.");}
  }
  async function changeBranchMemory(chat,branch,action,value){
    if(!BRANCH_MEMORY_UI_CANDIDATE||chatSending||chatSettingsBusy||chat!==currentChat()||!chat.branchRequired)return false;
    const transport=sharedSync,owner=currentUser?.id,id=chat.id,alive=()=>sharedSync===transport&&currentUser?.id===owner;
    chatSettingsBusy=true;chatSending=true;renderChatSettings();
    try{const state=await branchPickerModule.saveBranchMemory(transport,chat,branch,action,value,crypto.randomUUID());if(alive())toast(["saved","replayed"].includes(state)?"Память ветви сохранена.":state==="conflict"?"Версия изменилась. Обнови ветвь.":state==="turn_pending"?"Дождись завершения ответа.":"Изменение не сохранено.");}
    catch{if(alive())toast("Операция не подтверждена. Проверь ветвь перед повтором.");}
    finally{if(alive()){try{await reloadSharedHistory();if(alive()&&activeChatId===id&&currentChat()?.state==="active")await applySharedDetail(id);}catch{if(alive()){chatProfiles=null;renderHistory();toast("Обнови историю перед новым действием.");}}finally{if(alive()){chatSending=false;chatSettingsBusy=false;renderChat();}}}}
    return true;
  }
  function editBranchNote(chat,branch,note=null){
    if(chat!==currentChat()||chatSending||$("#appDialog").open)return;
    const kinds=chatSettingsModule.CHAT_NOTE_KINDS;
    openDialog(note?"Редактировать память ветви":"Новая запись ветви","Хранится только в выбранной ветви; записи других ветвей не передаются.","Сохранить",()=>changeBranchMemory(chat,branch,"upsert",{id:note?.id||crypto.randomUUID(),kind:$("#branchNoteKind").value,content:$("#branchNoteContent").value,pinned:$("#branchNotePinned").value==="yes"}),[
      {id:"branchNoteKind",label:"Тип",value:note?.kind||"fact",options:Object.entries(kinds).map(([value,label])=>({value,label}))},
      {id:"branchNoteContent",label:"Содержание (до 1000 байт)",value:note?.content||"",multiline:true,maxLength:1000},
      {id:"branchNotePinned",label:"Закрепление",value:note?.pinned?"yes":"no",options:[{value:"no",label:"Не закреплять"},{value:"yes",label:"Закрепить"}]}]);
  }
  async function showBranchMemory(chat,branch){
    if(!BRANCH_MEMORY_UI_CANDIDATE||!branchPickerModule||!chatSettingsModule||chat!==currentChat()||chatSending||$("#appDialog").open)return;
    const transport=sharedSync,owner=currentUser?.id,rev=chat.revision,dialog=$("#appDialog"),alive=()=>sharedSync===transport&&currentUser?.id===owner&&currentChat()===chat&&chat.revision===rev&&!chatSending;
    try{const view=await branchPickerModule.readBranchMemory(transport,chat,branch);if(!alive()||dialog.open)return;if(!view){toast("Память ветви ещё не включена.");return;}
      openDialog("Память ветви: "+branch.label,"Записи из других ветвей не передаются. Старые общие заметки не импортируются автоматически.","Закрыть",()=>{});
      const root=$("#dialogFields"),line=document.createElement("p");line.textContent=view.contextReady?(view.enabled?"Контекст активен.":"Контекст выключен."):"Использование памяти в ответах пока недоступно.";root.append(line);
      if(view.previousChatMemoryEnabled&&!view.configured){const p=document.createElement("p");p.textContent="Раньше была включена общая память. Выбери отдельную настройку этой ветви.";root.append(p);}
      const add=(parent,label,fn,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=label;b.disabled=disabled;b.addEventListener("click",()=>{if(alive()&&dialog.open)fn();});parent.append(b);};
      const closeThen=fn=>{dialog.close();fn();};
      add(root,"Добавить запись",()=>closeThen(()=>editBranchNote(chat,branch)),view.notes.length>=100);
      if(view.enabled||view.previousChatMemoryEnabled&&!view.configured)add(root,"Не использовать память",()=>{if(confirm("Отключить память для выбранной ветви?"))closeThen(()=>changeBranchMemory(chat,branch,"disable",null));});
      if(!view.enabled&&view.contextReady)add(root,"Включить память ветви",()=>{if(confirm("Использовать записи только этой ветви в будущих ответах?"))closeThen(()=>changeBranchMemory(chat,branch,"enable",null));});
      for(const note of view.notes){const row=document.createElement("section"),title=document.createElement("strong"),body=document.createElement("p");title.textContent=(note.pinned?"📌 ":"")+chatSettingsModule.CHAT_NOTE_KINDS[note.kind];body.textContent=note.content;row.append(title,body);root.append(row);add(row,"Изменить",()=>closeThen(()=>editBranchNote(chat,branch,note)));add(row,"Удалить",()=>{if(confirm("Удалить запись этой ветви с сервера?"))closeThen(()=>changeBranchMemory(chat,branch,"delete",{id:note.id}));});}
    }catch{if(alive())toast("Память ветви не подтверждена сервером.");}
  }
  function showUnconfirmedSharedAnswer(text){
    if(typeof text!=='string'||!text.trim())return;
    const row=document.createElement('div');row.className='message assistant';const content=document.createElement('div');content.className='message-content';content.textContent='Ответ получен, но сохранение не подтверждено. Скопируй его, не отправляя запрос повторно.\n\n'+text;row.appendChild(content);$('#messages').appendChild(row);
  }
  function renderSharedPending(c,box){
    if(!c.pendingTurn&&!c.uploadBatch&&!c.pendingUnavailable)return;
    const panel=document.createElement('div');panel.className='research-panel';panel.setAttribute('role','status');
    const line=document.createElement('div');panel.appendChild(line);
    const button=(label,action)=>{const b=document.createElement('button');b.type='button';b.className='outline-btn';b.textContent=label;b.disabled=chatSending;b.addEventListener('click',action);panel.appendChild(b);};
    if(c.pendingUnavailable){line.textContent='Не удалось проверить незавершённые операции. Обнови историю перед отправкой.';}
    if(c.pendingTurn){const t=c.pendingTurn;line.textContent=t.researchMode?'Есть незавершённое исследование или его ответ.':'Есть незавершённый запрос.';
      button(['prepared','research_pending'].includes(t.state)?'Продолжить запрос':'Проверить ответ',()=>continueSharedTurn(c,t));
      if(['prepared','research_pending'].includes(t.state))button('Отменить запрос',()=>cancelSharedTurn(c,t));
    }
    if(c.uploadBatch){const batch=c.uploadBatch;const info=document.createElement('div');info.textContent=batch.state==='ready'?'Загруженные файлы готовы. Их можно использовать при отправке нового сообщения.':'Загрузка ожидает подтверждения. Выбери те же файлы для продолжения или отмени загрузку.';panel.appendChild(info);
      const names=document.createElement('div');names.textContent=(batch.items||[]).map(x=>x.name).join(', ');panel.appendChild(names);
      button('Отменить загрузку',()=>cancelSharedUpload(c,batch));
    }box.appendChild(panel);
  }
  async function refreshSharedChat(id){
    await reloadSharedHistory();if(chats.some(x=>x.id===id&&x.state==='active'))await applySharedDetail(id);
  }
  async function completeSharedResearch(id,rq,job){
    if(!job)return {state:'research_pending',request:rq,preparedConfirmed:true};
    await chatResearch.resume(job);return await sharedSync.finishResearch(id,rq);
  }
  async function continueSharedTurn(c,t){
    if(chatSending||!sharedSync)return;
    if(['prepared','research_pending'].includes(t.state)&&!confirm('Продолжить сохранённый запрос? Если ответ ещё не запускался, это может быть оплачено.'))return;
    chatSending=true;chatResearch.lock(true);
    let result=null;
    try{
      if(t.state==='research_pending'){const r=await sharedSync.startResearch(c.id,t.request);result=await completeSharedResearch(c.id,t.request,r.researchId);}
      else result=await sharedSync.dispatchExact(c.id,t.request);
      await refreshSharedChat(c.id);
      if(result.state==='receipt_unconfirmed'&&result.content)showUnconfirmedSharedAnswer(result.content);
      if(result.state!=='settled')toast('Запрос ещё не завершён. Не отправляй его заново.');
    }catch{toast('Не удалось подтвердить результат. Проверь историю позже.');try{await refreshSharedChat(c.id);}catch{}if(result?.content)showUnconfirmedSharedAnswer(result.content);}
    finally{chatSending=false;chatResearch.lock(false);renderChat();if(result?.state==='receipt_unconfirmed'&&result.content)showUnconfirmedSharedAnswer(result.content);}
  }
  async function cancelSharedTurn(c,t){
    if(chatSending||!confirm('Отменить этот запрос? Уже начатый платный этап может быть оплачен.'))return;
    chatSending=true;try{const r=await sharedSync.cancelTurn(c.id,t,true);await refreshSharedChat(c.id);toast(r.state==='cancelled'?'Запрос отменён.':'Отмена ожидает сверки сервера.');}catch{toast('Отмена не подтверждена.');}finally{chatSending=false;renderChat();}
  }
  async function cancelSharedUpload(c,batch){
    if(chatSending||!confirm('Отменить эту загрузку и удалить уже подтверждённые файлы?'))return;
    chatSending=true;chatFiles.lock(true);try{const r=await sharedSync.cancelUpload(batch.batch,true);if(r.state==='cancelled')chatFiles.clear();await refreshSharedChat(c.id);toast(r.state==='cancelled'?'Загрузка отменена.':'Отмена ожидает сверки файлов.');}catch{toast('Отмена загрузки не подтверждена.');}finally{chatSending=false;chatFiles.lock(false);renderChat();}
  }
  async function sendSharedMessage(text,requestedFiles){
    if(currentChat()?.branchRequired){toast("Отправка из ветви пока недоступна.");return;}
    if(!sharedSync){toast('Общая история недоступна.');return;}
    const mode=chatResearch.mode(),project=chatProject;
    if(project&&(project.owner!==currentUser?.id||!workspaceEditable()||workspaceView.revision!==project.revision)){toast('Проект изменился. Выбери актуальную версию заново.');return;}
    if(project&&!confirm('Передать модели контекст проекта «'+project.name+'» (версия '+project.revision+')? В поиск, если он включён, попадёт только текст запроса.'))return;
    if(mode!=='off'&&!confirm('Запустить интернет-исследование? Поиск и ответ могут быть оплачены. В поиск отправляется текст запроса, содержимое вложений получает модель при подготовке ответа.'))return;
    const input=$('#messageInput'),button=$('#chatForm button[type="submit"]'),selected=$('#modelSelect').value;
    chatSending=true;button.disabled=true;input.disabled=true;chatFiles.lock(true);chatResearch.lock(true);renderProjectAttachment();
    let uncertainAnswer=null,id=null;
    try{
      const files=requestedFiles?[...await chatFiles.preparedFiles()]:[];if(requestedFiles&&!files.length)throw Error('Файлы не подготовлены. Выбери их снова.');if(project?.fileIds?.length){if(!confirm('Сохранить отдельные копии выбранных файлов в переписке? При удалении исходников из проекта копии останутся.'))return;files.push(...await sharedSync.projectCopyFiles(project,project.fileIds,'chat',true));}
      if(requestedFiles&&!files.length)throw Error('Файлы не подготовлены. Выбери их снова.');
      let c=currentChat();
      if(!c){const created=await sharedSync.create(Array.from(text).slice(0,34).join(''),selected);if(!['saved','replayed'].includes(created.state))throw Error('Чат не создан.');await reloadSharedHistory();activeChatId=created.id;c=currentChat();}
      if(!c||c.state!=='active')throw Error('Чат недоступен.');id=c.id;
      const pending=await sharedSync.pendingTurn(id);if(pending.state!=='not_found'){toast('Сначала продолжи или проверь прежний запрос.');await applySharedDetail(id);return;}
      const batch=await sharedSync.uploadForChat(id);let r;
      if(mode!=='off'){
        let started;
        if(files.length||batch.state==='ready'){
          const useExisting=batch.state==='ready'&&confirm('Использовать загруженные ранее файлы для исследования: '+(batch.items||[]).map(i=>i.name).join(', ')+'?');
          if(batch.state==='ready'&&!useExisting){await applySharedDetail(id);return;}
          started=await sharedSync.sendFiles(id,c.revision,selected,text,files,{useExisting,researchMode:mode,confirmed:true,project});
          if(started.preparedConfirmed)chatFiles.clear();
        }else{
          if(batch.state!=='not_found'){toast('Сначала завершите или отмените прежнюю загрузку.');await applySharedDetail(id);return;}
          started=project?await sharedSync.sendProject(id,c.revision,selected,text,project,{researchMode:mode,confirmed:true}):await sharedSync.prepareResearch(id,c.revision,selected,text,mode,true);
        }
        if(started.preparedConfirmed){input.value='';chatProject=null;}
        if(started.researchId)r=await completeSharedResearch(id,started.request,started.researchId);else r=started;
      }else if(files.length||batch.state==='ready'){
        const useExisting=batch.state==='ready'&&confirm('Использовать загруженные ранее файлы: '+(batch.items||[]).map(i=>i.name).join(', ')+'?');
        if(batch.state==='ready'&&!useExisting){await applySharedDetail(id);return;}
        r=await sharedSync.sendFiles(id,c.revision,selected,text,files,{useExisting,project,confirmed:project!==null});
        if(r.preparedConfirmed)chatFiles.clear();
      }else if(batch.state!=='not_found'){
        toast('Предыдущая загрузка не завершена. Выбери те же файлы или отмени её.');await applySharedDetail(id);return;
      }else r=project?await sharedSync.sendProject(id,c.revision,selected,text,project,{confirmed:true}):await sharedSync.send(id,c.revision,selected,text,'long');
      if(r.preparedConfirmed||['prepared','claimed','unknown','settled','cancelled','reconcile'].includes(r.state)){input.value='';chatProject=null;}
      if(r.state==='workspace_conflict'){await loadProjectsAndTasks();toast('Проект изменился на другом устройстве. Выбери проект заново; сообщение не отправлено.');return;}
      if(r.state==='receipt_unconfirmed'&&r.content)uncertainAnswer=r.content;
      await refreshSharedChat(id);
      if(r.state!=='settled')toast(r.state==='unknown'||r.state==='claimed'||r.state==='receipt_unconfirmed'?'Ответ ещё не подтверждён сервером. Не отправляй запрос повторно.':r.state==='upload_pending'?'Загрузка ожидает подтверждения. Продолжи её или отмени.':r.state==='model_unavailable'?'Модель недоступна; сообщение сохранено.':'Запрос не завершён: проверь актуальную переписку.');
    }catch(error){if(id)try{await refreshSharedChat(id);}catch{}toast(error.message||'Общая история недоступна.');}
    finally{chatSending=false;button.disabled=false;input.disabled=false;chatFiles.lock(false);chatResearch.lock(false);input.focus();renderChat();if(uncertainAnswer)showUnconfirmedSharedAnswer(uncertainAnswer);}
  }
const newChat=()=>{if(chatSending){toast("Дождись ответа.");return;}chatProject=null;chatResearch.clear();activeChatId=null;renderChat();renderHistory();go("chat");$("#messageInput").focus();};
  $("#newChat").addEventListener("click",newChat);
  $("#modelSelect").addEventListener("change", () => {
  const val = $("#modelSelect").value;
  $("#activeModelName").textContent = modelName();

  const icon = $(".model-select-wrap .provider-icon", $("#page-chat"));

  if (val === "deepseek") {
    icon.innerHTML = '<img src="./images/logos/deepseek.jpeg" alt="DeepSeek">';
    icon.classList.remove("openai");
    icon.classList.add("deepseek");
} else if (val === "gemini") {
  icon.innerHTML = '<img src="./images/logos/gemini.png" alt="Google Gemini">';
  icon.classList.remove("deepseek");
  icon.classList.add("openai");
  } else if (val === "future") {
    icon.textContent = "✧";
    icon.classList.remove("deepseek");
    icon.classList.add("openai");
  } else {
    icon.innerHTML = '<img src="./images/logos/gpt.jpeg" alt="ChatGPT">';
    icon.classList.remove("deepseek");
    icon.classList.add("openai");
  }

  toast("Выбрана модель: " + modelName());
});
  async function finishChatAnswer(c,selected,researchId,answerRequestId){
    const reply=await genapi.chat(selected,c.messages,{researchId,answerRequestId});
    const saved={id:crypto.randomUUID(),role:"assistant",content:reply.content,...(researchId?{research_job_id:researchId,citations:reply.citations||[]}:{} )};
    c.messages.push({...saved,model:modelLabels[selected]});if(activeChatId===c.id)renderChat();
    const {error:messageError}=await supabase.from("ai_messages").insert({chat_id:c.id,...saved});
    if(messageError)throw new Error("Ответ получен, но история не сохранена. Скопируй ответ; повторная отправка создаст новый платный запрос.");
    c.model=selected;const {error}=await supabase.from("ai_chats").update({updated_at:new Date().toISOString(),model:selected}).eq("id",c.id).eq("user_id",currentUser.id);
    if(error)toast("Сообщения сохранены, но дата чата не обновлена.");persistChats();
  }
  async function resumeChatResearch(c,message,newAnswer=false){
    if(chatSending)return;chatSending=true;chatResearch.lock(true);chatFiles.lock(true);
    const button=$("#chatForm button[type='submit']"),input=$("#messageInput");button.disabled=true;input.disabled=true;
    try{await chatResearch.resume(message.research_job_id);await finishChatAnswer(c,c.model||$("#modelSelect").value,message.research_job_id,newAnswer?crypto.randomUUID():message.id);}
    catch(error){toast(error.message);}finally{chatSending=false;chatResearch.lock(false);chatFiles.lock(false);button.disabled=false;input.disabled=false;renderChat();}
  }
  const sendMessage = async (text) => {
    text = (text || "").trim();
    const requestedFiles = chatFiles.count() > 0;
    if ((!text && !chatFiles.count()) || chatSending) return;
    if (!text) text = "Проанализируй прикреплённые файлы.";
    if (text.length > 12000) { toast("Сообщение слишком длинное: максимум 12000 символов."); return; }
    if(chatResearch.mode()!=="off"&&text.length>500){toast("Для интернет-поиска сократи запрос до 500 символов.");return;}
    if (!currentUser) { toast("Войди в аккаунт."); window.location.href = "auth.html"; return; }
    if(sharedRequested)return await sendSharedMessage(text,requestedFiles);
    const selected = $("#modelSelect").value;
    const button = $("#chatForm button[type='submit']");
    const input = $("#messageInput");
    chatSending = true; button.disabled = true; input.disabled = true;
    chatFiles.lock(true);
    chatResearch.lock(true);
    try {
      await chatFiles.ready();
      if (requestedFiles && !chatFiles.count()) throw new Error("Не удалось подготовить вложения. Выбери файлы снова.");
      let c = currentChat();
      const context = [...(c?.messages || []), { role: "user", content: text }];
      window.AIStudioGenAPI.context(context);
      if (!c) {
        const { data, error } = await supabase.from("ai_chats")
          .insert({ user_id: currentUser.id, title: text.slice(0, 34), model: selected }).select().single();
        if (error) throw new Error("Не удалось создать чат.");
        c = { ...data, messages: [] }; chats.unshift(c); activeChatId = c.id; renderHistory();
      }
      const files = await chatFiles.upload(currentUser.id, "chat", c.id);
      const userMessage = { id:crypto.randomUUID(),role: "user", content: text, ...(files.length ? { attachments: files } : {}) };
      context[context.length - 1] = userMessage;
      const { error: userMessageError } = await supabase.from("ai_messages").insert({ chat_id: c.id, ...userMessage });
      if (userMessageError) throw new Error("Не удалось сохранить сообщение с вложениями. Генерация не запускалась.");
      c.messages.push(userMessage); chatFiles.clear(); renderChat();
      if(chatResearch.mode()!=="off"){
        c.model=selected;const {error}=await supabase.from("ai_chats").update({model:selected}).eq("id",c.id).eq("user_id",currentUser.id);
        if(error)throw new Error("Не удалось сохранить модель для восстановления исследования.");
      }
      input.value = "";
      const researchId=await chatResearch.prepare({userId:currentUser.id,chatId:c.id,messageId:userMessage.id,prompt:text,onCreated:async id=>{const {error}=await supabase.from("ai_messages").update({research_job_id:id}).eq("id",userMessage.id).eq("chat_id",c.id);if(error)throw new Error("Не удалось связать исследование с сообщением.");userMessage.research_job_id=id;}});
      await finishChatAnswer(c,selected,researchId,userMessage.id);
      input.value = ""; input.style.height = "auto";
    } catch (error) { toast(error.message || "Не удалось получить ответ GenAPI."); }
    finally { chatSending = false; chatFiles.lock(false); chatResearch.lock(false); button.disabled = false; input.disabled = false; input.focus();renderChat(); }
  };
  $("#chatForm").addEventListener("submit",e=>{e.preventDefault();sendMessage($("#messageInput").value);});
  $("#messageInput").addEventListener("keydown",e=>{if(e.key==="Enter"&&!e.shiftKey){e.preventDefault();sendMessage(e.target.value);}});
  $$(".suggestion").forEach(b=>b.addEventListener("click",()=>sendMessage(b.dataset.prompt)));
  $("#clearHistory").addEventListener("click", () => {
  const clear = async () => {
    if(sharedRequested){toast('В закрытой проверке удаляй отдельные чаты из списка.');return;}
    if (chatSending) { toast("Дождись ответа."); return; }
    if (!currentUser) {
      toast("Сначала войди в аккаунт.");
      return;
    }

    try { await attachmentsUI.removeAllChatFiles(currentUser.id, "chat", "ai_chats"); }
    catch (error) { toast(error.message); return; }

    const { error } = await supabase
      .from("ai_chats")
      .delete()
      .eq("user_id", currentUser.id);

    if (error) {
      console.error("Ошибка очистки истории:", error);
      toast("Не удалось очистить историю.");
      return;
    }

    chats = [];
    activeChatId = null;

    persistChats();
    renderChat();
    toast("История чатов очищена.");
  };

  if ($("#confirmClear").checked) {
    openDialog(
      "Очистить историю?",
      "Все твои чаты будут удалены из аккаунта.",
      "Очистить",
      clear
    );
  } else {
    clear();
  }
});
  let comparison = null;
  let comparisonDraftId = null;
  let compareBusy = false;
  const compareControls = () => [$("#compareRun"), $("#comparePrompt"), $("#compareModel1"), $("#compareModel2")];
  function updateCompareModel(slot) {
    const model = $("#compareModel" + slot).value;
    const icon = $("#compareIcon" + slot);
    icon.className = "provider-icon " + (model === "deepseek" ? "deepseek" : model === "gemini" ? "gemini" : "openai");
    const img = document.createElement("img");
    img.src = { chatgpt: "./images/logos/gpt.jpeg", deepseek: "./images/logos/deepseek.jpeg", gemini: "./images/logos/gemini.png" }[model];
    img.alt = modelLabels[model]; icon.replaceChildren(img);
  }
  function resetComparison(clearFiles=false) {
    compareResearch.clear();if(clearFiles)compareFiles.clear();
    comparison = null;compareBusy=false;
    compareControls().forEach(control=>{control.disabled=false;});compareFiles.lock(false);compareResearch.lock(false);
    $("#compareNativeActions")?.replaceChildren();
    for (const slot of [1, 2]) {
      $("#compareAnswer" + slot).textContent = "Ответ появится после отправки запроса.";
      $("#compareState" + slot).textContent = "Готов к запуску";
      $("#compareCopy" + slot).disabled = true;
      $("#compareRetry" + slot).hidden = true;
    }
    $("#compareStatus").textContent = "Два независимых ответа на один запрос. Каждый запуск оплачивается отдельно.";
  }
  async function compareSlot(slot, round) {
    const current=()=>comparison===round&&currentUser?.id===round.owner;
    if(!current())return;
    const model = round.models[slot - 1];
    const state = $("#compareState" + slot);
    const answer = $("#compareAnswer" + slot);
    const started = Date.now();
    state.textContent = modelLabels[model] + " · Получаем ответ…";
    answer.classList.remove("muted-answer"); answer.textContent = "Ожидаем ответ GenAPI…";
    round.results[slot] = { status: "running" };
    try {
      const result = sharedRequested?await sharedSync.compareText(model,round.prompt,round.attemptIds[slot]):await genapi.chat(model, [{ role: "user", content: round.prompt, ...(round.attachments?.length ? { attachments: round.attachments } : {}) }],{researchId:round.researchId,answerRequestId:round.answerIds?.[slot]||round.messageId});
      if(!current())return;
      if(sharedRequested&&(!['response_ready','receipt_unconfirmed'].includes(result.state)||typeof result.content!=='string')){round.results[slot]={status:result.state==='model_unavailable'?'error':'unknown'};answer.textContent='Ответ не подтверждён. Автоматический повтор отключён.';state.textContent=modelLabels[model]+' · Не подтверждено';return;}
      round.results[slot] = { status: "success", content: result.content };
      answer.textContent = result.content;
      researchUI?.renderAnswer(result,answer);
      state.textContent = modelLabels[model] + " · Готово за " + Math.ceil((Date.now() - started) / 1000) + " с" + (sharedRequested&&result.state==='receipt_unconfirmed'?' · Квитанция не подтверждена; не повторяй запрос':'');
      if (round.chatId) {
        try {
          const { error } = await supabase.from("multi_ai_messages").insert({ chat_id: round.chatId, role: "assistant", model_key: model, speaker: modelLabels[model], content: result.content,...(round.researchId?{research_job_id:round.researchId,citations:result.citations||[]}:{} ) });
          if (error) throw error;
        } catch { round.results[slot].unsaved = true; state.textContent += " · Ответ не сохранён, скопируй его"; }
      }
    } catch (error) {
      if(!current())return;
      round.results[slot] = { status: sharedRequested ? "unknown" : "error" };
      answer.textContent = error.message || "Не удалось получить ответ.";
      state.textContent = modelLabels[model] + " · Ошибка";
    }
  }
  async function executeComparison(round, slots) {
    compareBusy = true;
    compareFiles.lock(true);
    compareResearch.lock(true);
    compareControls().forEach(control => { control.disabled = true; });
    for (const slot of [1, 2]) { $("#compareCopy" + slot).disabled = true; $("#compareRetry" + slot).hidden = true; }
    $("#compareStatus").textContent = "Выполняем " + slots.length + " " + (slots.length === 1 ? "запрос" : "запроса") + " GenAPI…";
    try { await Promise.all(slots.map(slot => compareSlot(slot, round))); }
    finally {
      if(comparison!==round||currentUser?.id!==round.owner)return;
      compareBusy = false; compareControls().forEach(control => { control.disabled = false; });
      compareFiles.lock(false);
      compareResearch.lock(false);
      const success = [1, 2].filter(slot => round.results[slot]?.status === "success").length;
      $("#compareStatus").textContent = "Готово ответов: " + success + " из 2. " + (round.chatId ? "Диалог доступен в истории Мульти-ИИ." : "Результаты доступны до перезагрузки страницы.");
      for (const slot of [1, 2]) {
        $("#compareCopy" + slot).disabled = round.results[slot]?.status !== "success";
        $("#compareRetry" + slot).hidden = round.results[slot]?.status !== "error";
      }
    }
  }
  for (const slot of [1, 2]) {
    $("#compareModel" + slot).addEventListener("change", () => { if (!compareBusy) { resetComparison(); updateCompareModel(slot); } });
    $("#compareCopy" + slot).addEventListener("click", async () => {
      const content = comparison?.results[slot]?.content;
      if (!content) return;
      try { await navigator.clipboard.writeText(content); toast("Ответ скопирован."); }
      catch { toast("Выдели ответ и скопируй вручную."); }
    });
    $("#compareRetry" + slot).addEventListener("click", async () => {
      if (compareBusy || !comparison || comparison.results[slot]?.status !== "error") return;
      if(sharedRequested){if(!confirm('Запустить новый отдельный запрос? Он может быть оплачен.'))return;comparison.attemptIds[slot]=crypto.randomUUID();}
      if(comparison.researchId){comparison.answerIds||={};comparison.answerIds[slot]=crypto.randomUUID();}
      await executeComparison(comparison, [slot]);
    });
    updateCompareModel(slot);
  }
  function compareNativeCurrent(q){return comparison===q&&currentUser?.id===q.owner&&sharedMulti===q.client;}
  function compareNativeUnresolved(q){if(!q.nativeRound)return true;const r=q.nativeRound;return r.uploadPending||r.status==='receipt_unconfirmed'||['ready','claimed','settlement_unknown'].includes(r.status)||r.status==='stopped'&&(r.canResume||r.canRetry||r.canSkip||r.canReconcile||r.researchCancelRequested&&['queued','running','unknown'].includes(r.researchStatus));}
  function compareNativePanel(q){
    if(!compareNativeCurrent(q))return;let panel=$("#compareNativeActions");if(!panel){panel=document.createElement("div");panel.id="compareNativeActions";panel.className="workflow-actions";$("#compareStatus").after(panel);}panel.replaceChildren();
    const r=q.nativeRound;if(!r)return;
    const unsettled=compareNativeUnresolved(q);
    compareControls().forEach(c=>c.disabled=compareBusy||unsettled);compareFiles.lock(compareBusy||unsettled);compareResearch.lock(compareBusy||unsettled);
    for(const slot of [1,2]){const p=q.participants[slot-1],reply=r.replies?.find(x=>x.modelId===p.modelId&&x.index===slot-1),answer=$("#compareAnswer"+slot),state=$("#compareState"+slot);$("#compareRetry"+slot).hidden=true;
      if(reply){q.results[slot]={status:"success",content:reply.text};answer.textContent=reply.text;answer.classList.remove("muted-answer");researchUI?.renderAnswer({...reply,content:reply.text,research_job_id:reply.researchId},answer);state.textContent=p.name+" · Готово";$("#compareCopy"+slot).disabled=false;}
      else {$("#compareCopy"+slot).disabled=true;answer.textContent=r.researchMode&&r.researchStatus!=="ready"?"Идёт общее исследование; ответ ещё не сформирован.":"Ответ пока не подтверждён.";state.textContent=p.name+" · "+(r.status==="settlement_unknown"?"Неподтверждённый результат":"Ожидание");}
    }
    const count=Object.values(q.results).filter(x=>x.status==="success").length;
    $("#compareStatus").textContent=r.uploadPending?"Файлы ожидают подтверждения. Продолжить загрузку можно в Мульти-ИИ.":r.status==="completed"?"Готово ответов: "+count+" из 2. Сравнение сохранено в истории Мульти-ИИ.":r.status==="receipt_unconfirmed"?"Создание сравнения не подтверждено. Проверь тот же раунд, не запускай повторно.":r.researchCancelState==="cancellation_pending"?"Отмена запрошена; ждём подтверждения начатых шагов.":"Сравнение: "+(r.researchStatus||r.status)+". Ответов "+count+" из 2. История сохраняется на сервере.";
    const add=(name,action,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=name;b.disabled=disabled;b.addEventListener("click",action);panel.append(b);};
    if(unsettled&&!r.uploadPending){
      add("Проверить состояние",()=>checkNativeComparison(q,false),compareBusy);
      if(r.status==="ready"&&!r.researchCancelRequested)add("Продолжить",()=>checkNativeComparison(q,true),compareBusy);
      if(["ready","claimed"].includes(r.status)||r.researchCancelRequested&&["queued","running","unknown"].includes(r.researchStatus))add(r.researchCancelRequested?"Проверить отмену":"Остановить",async()=>{if(q.stopping||!compareNativeCurrent(q)||!confirm("Остановить сравнение? Уже начатый запрос может быть оплачен."))return;q.stopping=true;try{const next=r.researchMode?await q.client.cancelResearch(r,true):await q.client.control(r,"stop");if(compareNativeCurrent(q)){q.nativeRound=next;compareNativePanel(q);}}catch{if(compareNativeCurrent(q))toast("Остановка не подтверждена.");}finally{q.stopping=false;}});
    }
    if(r.chatId)add("Открыть в Мульти-ИИ",async()=>{if(compareBusy||!compareNativeCurrent(q))return;await loadSharedMultiList();if(!compareNativeCurrent(q))return;const row=sharedMultiRows.find(x=>x.chat_id===r.chatId&&x.branch_id===r.branchId);if(row){go("multi");await openSharedMulti(row);}else toast("Обнови список Мульти-ИИ.");},compareBusy);
    if(unsettled)add("Оставить в истории и закрыть сравнение",()=>{if(compareBusy||!compareNativeCurrent(q)||!confirm("Незавершённый раунд останется доступен в Мульти-ИИ. Не запускай этот же запрос снова."))return;resetComparison(true);},compareBusy);
  }
  async function checkNativeComparison(q,proceed){
    if(compareBusy||!compareNativeCurrent(q)||!q.nativeRound?.id)return;compareBusy=true;compareNativePanel(q);
    try{const r=await q.client.status(q.nativeRound.id);if(!compareNativeCurrent(q))return;if(r.chatId!==q.nativeRound.chatId||r.branchId!==q.nativeRound.branchId||r.discussionMode!=="independent")throw Error("Независимый раунд не подтверждён.");q.nativeRound=r;compareNativePanel(q);
      if(proceed&&r.status==="ready"&&!r.researchCancelRequested){const next=await q.client.run({...r,interrupted:false},state=>{if(!compareNativeCurrent(q))throw Error("Account changed");q.nativeRound=state;compareNativePanel(q);});if(compareNativeCurrent(q))q.nativeRound=next;}
    }catch(error){if(compareNativeCurrent(q))toast(error.message||"Сравнение не подтверждено.");}
    finally{if(compareNativeCurrent(q)){compareBusy=false;compareNativePanel(q);await loadSharedMultiList();}}
  }
  async function startNativeComparison(prompt,models,mode,hasFiles){
    const client=sharedMulti,owner=currentUser?.id;if(!client||!owner)throw Error("Серверное сравнение пока недоступно.");
    if(mode!=="off"&&(!sharedMultiCaps?.nativeResearch||prompt.trim().length>500))throw Error("Совместное исследование пока недоступно или запрос слишком длинный.");
    if(hasFiles&&!sharedMultiCaps?.richAttachments)throw Error("Вложения сравнения пока недоступны.");
    const participants=client.participants(models);
    if(!confirm("Запустить независимое сравнение? Ответы участников сохранятся на сервере. "+(mode!=="off"?"В поиск уйдёт только введённый запрос. ":"")+(hasFiles?"Файлы будут переданы выбранным моделям. ":"")+"Запросы могут быть оплачены отдельно."))return;
    const q={native:true,owner,client,participants,models,prompt,results:{},nativeRound:null,stopping:false};comparison=q;compareBusy=true;compareControls().forEach(c=>c.disabled=true);compareFiles.lock(true);compareResearch.lock(true);
    try{
      const files=hasFiles?await compareFiles.preparedFiles():[];if(!compareNativeCurrent(q))return;if(hasFiles&&!files.length)throw Error("Вложения не подготовлены.");
      const args={chatId:crypto.randomUUID(),branchId:crypto.randomUUID(),roundId:crypto.randomUUID(),prompt,participants,sequential:false,sharePreviousRounds:false};
      q.nativeRound={id:args.roundId,chatId:args.chatId,branchId:args.branchId,status:"receipt_unconfirmed",interrupted:true};
      const r=mode!=="off"?await client.startResearch({...args,mode,confirmed:true,withFiles:hasFiles,files}):await client.startWithFiles({...args,files});if(!compareNativeCurrent(q))return;
      q.nativeRound=r;if(!r.uploadPending&&r.status!=="receipt_unconfirmed"&&r.discussionMode!=="independent")throw Error("Независимый режим не подтверждён; запросы моделей не запущены.");
      if(!hasFiles||r.preparedConfirmed)compareFiles.clear();compareNativePanel(q);
      if(!r.interrupted&&!r.uploadPending&&r.status==="ready"&&r.discussionMode==="independent"){const next=await client.run(r,state=>{if(!compareNativeCurrent(q))throw Error("Account changed");q.nativeRound=state;compareNativePanel(q);});if(compareNativeCurrent(q))q.nativeRound=next;}
    }catch(error){if(compareNativeCurrent(q))toast(error.message||"Сравнение не подтверждено.");}
    finally{if(compareNativeCurrent(q)){compareBusy=false;if(!q.nativeRound){compareControls().forEach(c=>c.disabled=false);compareFiles.lock(false);compareResearch.lock(false);}else compareNativePanel(q);await loadSharedMultiList();}}
  }
  $("#compareRun").addEventListener("click", async () => {
    if (compareBusy) return;
    if (!currentUser) { toast("Сначала войди в аккаунт."); return; }
    try {
      const prompt = workflows.validatePrompt($("#comparePrompt").value.trim() || (compareFiles.count() ? "Проанализируй прикреплённые файлы." : ""));
      if(compareResearch.mode()!=="off"&&prompt.length>500)throw new Error("Для интернет-поиска сократи запрос до 500 символов.");
      const models = [$("#compareModel1").value, $("#compareModel2").value];
      if (models[0] === models[1]) { toast("Выбери две разные модели для сравнения."); return; }
      if(sharedRequested&&!sharedSync){toast("Серверное сравнение пока недоступно.");return;}
      if(sharedRequested&&(compareFiles.count()||compareResearch.mode()!=='off')){await startNativeComparison(prompt,models,compareResearch.mode(),compareFiles.count()>0);return;}
      comparison = { owner:currentUser.id,prompt, models, results: {}, attachments: [],messageId:crypto.randomUUID(),attemptIds:{1:crypto.randomUUID(),2:crypto.randomUUID()} };
      const requestedCompareFiles=compareFiles.count()>0;
      if (requestedCompareFiles || compareResearch.mode()!=="off") {
        compareBusy = true; compareFiles.lock(true); compareControls().forEach(control => { control.disabled = true; });
        compareResearch.lock(true);
        try {
          await compareFiles.ready();
          if (requestedCompareFiles&&!compareFiles.count()) throw new Error("Не удалось подготовить вложения. Выбери файлы снова.");
          if (!comparisonDraftId) {
            const { data, error } = await supabase.from("multi_ai_chats").insert({ user_id: currentUser.id, title: "Сравнение: " + prompt.slice(0, 32), selected_models: models, sequential_mode: false }).select("id").single();
            if (error) throw new Error("Не удалось создать диалог для сравнения.");
            comparisonDraftId = data.id;
          }
          comparison.chatId = comparisonDraftId;
          comparison.attachments = await compareFiles.upload(currentUser.id, "multi", comparisonDraftId);
          const { error: saveError } = await supabase.from("multi_ai_messages").insert({ id:comparison.messageId,chat_id: comparisonDraftId, role: "user", speaker: "Ты", content: prompt, attachments: comparison.attachments });
          if (saveError) throw new Error("Не удалось сохранить сообщение в истории. Генерации не запускались.");
          compareFiles.clear();
          comparison.researchId=await compareResearch.prepare({userId:currentUser.id,chatId:comparison.chatId,messageId:comparison.messageId,prompt,onCreated:async id=>{const {error}=await supabase.from("multi_ai_messages").update({research_job_id:id}).eq("id",comparison.messageId).eq("chat_id",comparison.chatId);if(error)throw new Error("Не удалось сохранить связь исследования.");}});
          comparisonDraftId = null;
          await loadMultiChatList();
        } finally { compareBusy = false; compareFiles.lock(false); compareResearch.lock(false); compareControls().forEach(control => { control.disabled = false; }); }
      }
      await executeComparison(comparison, [1, 2]);
    } catch (error) { toast(error.message); }
  });

  // ===== МУЛЬТИ-ИИ: ОБЩИЙ ДИАЛОГ С СОХРАНЕНИЕМ =====

  let currentMultiChatId = null;

  let multiSending = false;
  let multiOpening = false;
  const multiHistoryCache = new Map();

  function addMultiMessage(speaker, content, role = "assistant", files = [], metadata = {}) {
    const box = $("#multiMessages");
    const welcome = $(".multi-welcome", box);

    if (welcome) welcome.remove();

    const row = document.createElement("div");
    row.className = "multi-message-row " + role;

    const name = document.createElement("strong");
    name.className = "multi-message-speaker";
    name.textContent = speaker;

    const text = document.createElement("div");
    text.className = "multi-message-content";
    text.textContent = content;
    if(sharedRequested&&role==="user"&&metadata.project_context)renderCanonicalProjectCard({snapshot:metadata.project_context},text);
    researchUI?.renderAnswer({...metadata,content},text);
    attachmentsUI.renderSaved(files, text);

    row.append(name, text);
    box.appendChild(row);
    box.scrollTop = box.scrollHeight;
    if (role === "assistant") {
      const copy = document.createElement("button"); copy.type = "button"; copy.className = "text-action"; copy.textContent = "Скопировать ответ";
      copy.addEventListener("click", async () => {
        try { await navigator.clipboard.writeText(text.textContent); toast("Ответ скопирован."); }
        catch { toast("Выдели ответ и скопируй вручную."); }
      });
      row.appendChild(copy);
    }
    return row;
  }

  // Сохраняем одно сообщение в Supabase
  async function saveMultiMessage(chatId, role, speaker, content, modelKey = null, files = [], metadata = {}) {
    const { error } = await supabase
      .from("multi_ai_messages")
      .insert({
        chat_id: chatId,
        role: role,
        model_key: modelKey,
        speaker: speaker,
        content: content,
        ...(files.length ? { attachments: files } : {}),...metadata
      });

    if (error) {
      console.error("Ошибка сохранения сообщения Мульти-ИИ:", error);
      throw error;
    }
  }

  // Создаём диалог при первом сообщении
  async function createMultiChat(prompt, models, sequential) {
    if (!currentUser) {
      throw new Error("Пользователь не авторизован.");
    }

    const title = prompt.length > 40
      ? prompt.slice(0, 40) + "…"
      : prompt;

    const { data, error } = await supabase
      .from("multi_ai_chats")
      .insert({
        user_id: currentUser.id,
        title: title,
        selected_models: models,
        sequential_mode: sequential
      })
      .select("id")
      .single();

    if (error) {
      console.error("Ошибка создания диалога Мульти-ИИ:", error);
      throw error;
    }

    currentMultiChatId = data.id;
    multiHistoryCache.set(data.id, []);
    return data.id;
  }

  // Обновляем настройки и дату диалога
  async function updateMultiChat(models, sequential) {
    if (!currentMultiChatId) return;

    const { error } = await supabase
      .from("multi_ai_chats")
      .update({
        selected_models: models,
        sequential_mode: sequential,
        updated_at: new Date().toISOString()
      })
      .eq("id", currentMultiChatId)
      .eq("user_id", currentUser.id);

    if (error) {
      console.error("Ошибка обновления диалога Мульти-ИИ:", error);
      throw error;
    }
  }

    // Загружаем список диалогов Мульти-ИИ
  async function loadMultiChatList() {
    if (!currentUser) return;
    if(sharedRequested){await loadSharedMultiList();return;}

    const list = $("#multiChatList");

    const { data: chats, error } = await supabase
      .from("multi_ai_chats")
      .select("id, title, updated_at")
      .eq("user_id", currentUser.id)
      .order("updated_at", { ascending: false });

    if (error) {
      console.error("Ошибка загрузки списка Мульти-ИИ:", error);
      list.textContent = "Не удалось загрузить диалоги.";
      return;
    }

    list.innerHTML = "";

    if (!chats || chats.length === 0) {
      list.textContent = "Пока нет сохранённых диалогов.";
      return;
    }

    chats.forEach(chat => {
      const row = document.createElement("div");
      row.className = "multi-chat-row";

      const openButton = document.createElement("button");
      openButton.type = "button";
      openButton.className = "multi-chat-list-item";
      openButton.textContent = chat.title || "Новый диалог";

      if (chat.id === currentMultiChatId) {
        openButton.classList.add("active");
      }

      openButton.addEventListener("click", async () => {
        await openMultiChat(chat.id);
      });

      const deleteButton = document.createElement("button");
      deleteButton.type = "button";
      deleteButton.className = "delete-multi-chat-btn";
      deleteButton.textContent = "×";
      deleteButton.title = "Удалить диалог";
      deleteButton.setAttribute("aria-label", "Удалить диалог");

      deleteButton.addEventListener("click", async () => {
        if (multiSending || chatSending) { toast("Дождись завершения ответов."); return; }
        const confirmed = confirm(
          `Удалить диалог «${chat.title || "Новый диалог"}»?\n\nЭто действие нельзя отменить.`
        );

        if (!confirmed) return;

        try { await attachmentsUI.removeChatFiles(currentUser.id, "multi", chat.id); }
        catch (error) { toast(error.message); return; }

        const { error: deleteError } = await supabase
          .from("multi_ai_chats")
          .delete()
          .eq("id", chat.id)
          .eq("user_id", currentUser.id);

        if (deleteError) {
          console.error("Ошибка удаления диалога:", deleteError);
          toast("Не удалось удалить диалог.");
          return;
        }

        multiHistoryCache.delete(chat.id);
        if (currentMultiChatId === chat.id) {
          currentMultiChatId = null;

          $("#multiMessages").innerHTML = `
            <div class="multi-welcome">
              <div class="multi-welcome-icon">✳</div>
              <h2>Новый диалог</h2>
              <p>Напиши сообщение, чтобы начать новую переписку.</p>
            </div>
          `;

          $("#multiMessageInput").value = "";
        }

        await loadMultiChatList();
        toast("Диалог удалён.");
      });

      row.appendChild(openButton);
      row.appendChild(deleteButton);
      list.appendChild(row);
    });
  }

  // Открываем выбранный диалог
  async function openMultiChat(chatId) {
    if(sharedRequested){const row=sharedMultiRows.find(x=>x.chat_id===chatId);if(row)await openSharedMulti(row);return;}
    if (multiOpening) return;
    if (multiSending || multiOpening) { toast("Дождись завершения текущего действия."); return; }
    if (!currentUser) return;

    multiOpening = true;
    multiResearch.clear();
    try {
    const { data: chat, error: chatError } = await supabase
      .from("multi_ai_chats")
      .select("id, title, selected_models, sequential_mode")
      .eq("id", chatId)
      .eq("user_id", currentUser.id)
      .maybeSingle();

    if (chatError || !chat) {
      console.error("Ошибка открытия диалога:", chatError);
      toast("Не удалось открыть диалог.");
      return;
    }

    const { data: messages, error: messagesError } = await supabase
      .from("multi_ai_messages")
      .select("id, role, model_key, speaker, content, created_at, attachments, research_job_id, citations")
      .eq("chat_id", chat.id)
      .order("created_at", { ascending: true });

    if (messagesError) {
      console.error("Ошибка загрузки сообщений:", messagesError);
      toast("Не удалось загрузить сообщения.");
      return;
    }

    currentMultiChatId = chat.id;
    const cached = multiHistoryCache.get(chat.id);
    const visibleMessages = cached?.some(message => message.saved === false) ? cached : (messages || []);
    multiHistoryCache.set(chat.id, visibleMessages);

    const selectedModels = Array.isArray(chat.selected_models)
      ? chat.selected_models
      : ["chatgpt", "deepseek"];

    $$('input[name="multiModel"]').forEach(input => {
      input.checked = selectedModels.includes(input.value);
    });

    $("#multiAutoMode").checked = chat.sequential_mode !== false;

    const box = $("#multiMessages");
    box.innerHTML = "";

    if (visibleMessages.length === 0) {
      box.innerHTML = `
        <div class="multi-welcome">
          <div class="multi-welcome-icon">✳</div>
          <h2>Продолжим диалог</h2>
          <p>Напиши сообщение, чтобы продолжить работу команды ИИ.</p>
        </div>
      `;
    } else {
      visibleMessages.forEach(message => {
        addMultiMessage(
          message.speaker,
          message.content,
          message.role === "user" ? "user" : "assistant",
          message.attachments,
          message
        );
      });
    }

    $("#multiRunStatus").textContent = visibleMessages.some(message => message.saved === false) ? "Есть ответы, не сохранённые на сервере. Скопируй их перед закрытием страницы." : "История загружена. Можно продолжить обсуждение.";
    const pending=visibleMessages.findLast(message=>message.role==="user");
    if(pending?.research_job_id&&selectedModels.some(model=>!visibleMessages.some(message=>message.role==="assistant"&&message.research_job_id===pending.research_job_id&&message.model_key===model))){
      multiResearch.offerResume(pending.research_job_id,async(_,newAnswer)=>{
        if(multiSending)return;multiSending=true;multiResearch.lock(true);multiFiles.lock(true);
        const button=$("#multiChatForm button[type='submit']"),input=$("#multiMessageInput");button.disabled=true;input.disabled=true;
        try{await multiResearch.resume(pending.research_job_id);const missing=selectedModels.filter(model=>!visibleMessages.some(message=>message.role==="assistant"&&message.research_job_id===pending.research_job_id&&message.model_key===model));await runMultiDiscussion(chat.id,missing,chat.sequential_mode!==false,pending.content,pending.research_job_id,newAnswer?crypto.randomUUID():pending.id);}
        finally{multiSending=false;multiResearch.lock(false);multiFiles.lock(false);button.disabled=false;input.disabled=false;}
      });
    }
    await loadMultiChatList();
    } catch { toast("Не удалось открыть диалог."); }
    finally { multiOpening = false; }
  }

  // Загружаем список и последний диалог
  async function loadLatestMultiChat() {
    if (!currentUser) return;
    if(sharedRequested){await loadSharedMultiList();if(sharedMultiRows.length)await openSharedMulti(sharedMultiRows[0]);return;}

    await loadMultiChatList();

    const { data: chat, error } = await supabase
      .from("multi_ai_chats")
      .select("id")
      .eq("user_id", currentUser.id)
      .order("updated_at", { ascending: false })
      .limit(1)
      .maybeSingle();

    if (error) {
      console.error("Ошибка загрузки последнего диалога:", error);
      return;
    }

    if (chat) {
      await openMultiChat(chat.id);
    } else {
      currentMultiChatId = null;
    }
  }
  
  // Удаляем все диалоги Мульти-ИИ текущего пользователя
  $("#deleteAllMultiChatsBtn").addEventListener("click", async () => {
    if (multiSending || multiOpening) { toast("Дождись завершения текущего действия."); return; }
    if (!currentUser) {
      toast("Сначала войди в аккаунт.");
      return;
    }

    const confirmed = confirm(
      "Удалить ВСЕ диалоги Мульти-ИИ?\n\nВся история этих диалогов будет удалена. Это действие нельзя отменить."
    );

    if (!confirmed) return;
    if(sharedRequested){if(sharedMultiRows.some(x=>x.legacy)){toast('Сначала подключи старые диалоги к общей истории.');return;}
      const client=sharedMulti,owner=currentUser.id;multiSending=true;
      try{const ids=[...new Set(sharedMultiRows.filter(x=>!x.pendingOnly).map(x=>x.chat_id))];if(ids.length)await client.remove(ids,true);if(sharedMulti!==client||currentUser?.id!==owner)return;nativeMultiState=null;currentMultiChatId=null;multiFiles.clear();$('#multiMessages').replaceChildren();toast(sharedMultiRows.some(x=>x.pendingOnly)?'Диалоги удалены. Незавершённые загрузки можно отменить отдельно.':'Диалоги удалены.');}
      catch(error){if(sharedMulti===client&&currentUser?.id===owner)toast(error.message||'Удаление не подтверждено; проверь незавершённые раунды.');}
      finally{if(sharedMulti===client&&currentUser?.id===owner){multiSending=false;await loadSharedMultiList();}}
      return;}

    try { await attachmentsUI.removeAllChatFiles(currentUser.id, "multi", "multi_ai_chats"); }
    catch (error) { toast(error.message); return; }

    const { error } = await supabase
      .from("multi_ai_chats")
      .delete()
      .eq("user_id", currentUser.id);

    if (error) {
      console.error("Ошибка удаления всех диалогов:", error);
      toast("Не удалось удалить диалоги.");
      return;
    }

    currentMultiChatId = null;

    $("#multiMessages").innerHTML = `
      <div class="multi-welcome">
        <div class="multi-welcome-icon">✳</div>
        <h2>Новый диалог</h2>
        <p>Напиши сообщение, чтобы начать новую переписку.</p>
      </div>
    `;

    $("#multiMessageInput").value = "";
    multiHistoryCache.clear();
    $("#multiRunStatus").textContent = "Диалоги удалены. Можно начать новое обсуждение.";

    await loadMultiChatList();
    toast("Все диалоги удалены.");
  });
  
  // Создаём новый пустой диалог
  $("#newMultiChatBtn").addEventListener("click", () => {
    if (multiSending || multiOpening) { toast("Дождись завершения текущего действия."); return; }
    multiResearch.clear();
    if(sharedRequested&&multiFiles.count()&&!confirm('Сбросить локально выбранные файлы при переходе в новый диалог?'))return;
    if(sharedRequested)multiFiles.clear();
    nativeMultiState=null;currentMultiChatId = null;multiProject=null;if(sharedRequested){multiControlsPanel();nativePreviousToggle().checked=true;renderMultiProjectAttachment();}
    $("#multiRunStatus").textContent = "Новый диалог. Выбери участников и отправь задачу.";

    const box = $("#multiMessages");
    box.innerHTML = `
      <div class="multi-welcome">
        <div class="multi-welcome-icon">✳</div>
        <h2>Новый диалог</h2>
        <p>Напиши сообщение, чтобы начать новую переписку.</p>
      </div>
    `;

    $("#multiMessageInput").value = "";
    loadMultiChatList();
    $("#multiMessageInput").focus();
  });

  function nativePreviousToggle(){
    let input=$('#multiSharePrevious');if(input)return input;
    const label=document.createElement('label');label.className='multi-auto-mode';
    input=document.createElement('input');input.type='checkbox';input.id='multiSharePrevious';input.checked=true;
    const title=document.createElement('span');title.textContent='Учитывать прошлые сообщения и файлы';
    label.append(input,title);$('.multi-participants',$('#page-multi')).append(label);return input;
  }
  const nativeStableModel=key=>({chatgpt:'gpt-6-sol',deepseek:'deepseek-v4-1-flash',gemini:'gemini-3-7-flash'}[key]||key);
  function selectNativeModels(modelIds){const selected=new Set(modelIds);$$('input[name="multiModel"]').forEach(input=>input.checked=!input.disabled&&selected.has(nativeStableModel(input.value)));}
  function renderNativeCatalog(catalog){
    if(!Array.isArray(catalog)||!catalog.length)return;
    const selected=$$('input[name="multiModel"]:checked').map(i=>nativeStableModel(i.value)),container=$('.multi-participant-options',$('#page-multi'));
    if(!container)return;
    container.replaceChildren();for(const m of catalog){const label=document.createElement('label'),input=document.createElement('input'),name=document.createElement('span');input.type='checkbox';input.name='multiModel';input.value=m.id;input.disabled=!m.available;input.checked=m.available&&selected.includes(m.id);name.textContent=m.name+(m.available?'':' · недоступна');label.append(input,name);container.appendChild(label);}
    const heading=$('.multi-participants-heading span',$('#page-multi'));if(heading)heading.textContent='Порядок обсуждения — по списку';
    nativePreviousToggle();
  }
  function multiControlsPanel(){
    let el=$('#sharedMultiControls');if(!el){el=document.createElement('div');el.id='sharedMultiControls';$('#multiRunStatus').after(el);}el.replaceChildren();return el;
  }
  function nativeControlButton(panel,label,fn,disabled=false){const b=document.createElement('button');b.type='button';b.className='outline-btn';b.textContent=label;b.disabled=disabled;b.addEventListener('click',fn);panel.appendChild(b);}
  function renderNativeRound(round){
    renderMultiProjectAttachment();const panel=multiControlsPanel();if(!round)return;
    const status=round.status,active=['ready','claimed','settlement_unknown','stopped','receipt_unconfirmed'].includes(status);
    $('#multiRunStatus').textContent=status==='completed'?'Обсуждение завершено. История сохранена на сервере.':status==='receipt_unconfirmed'?'Создание раунда не подтверждено. Проверь состояние, не отправляй заново.':status==='settlement_unknown'?'Результат участника не подтверждён. Автоповтор отключён.':'Состояние раунда: '+status;
    if(active)nativeControlButton(panel,'Проверить состояние',async()=>{if(multiSending)return;try{const client=sharedMulti,current=nativeMultiState,r=await client.status(round.id);if(sharedMulti!==client||nativeMultiState!==current)return;current.round=r;if(current.awaitingRich&&r.attachments?.length){current.awaitingRich=false;multiFiles.clear();$('#multiMessageInput').value='';}renderNativeRound(r);await refreshNativeMessages();}catch{toast('Сервер не подтвердил состояние.');}},multiSending);
    if(round.researchMode){const labels={queued:'Поисковый запрос в очереди',running:'Идёт общее исследование',ready:'Материалы получены; участники отвечают по источникам',failed:'Исследование завершилось с ошибкой',unknown:'Результат поискового шага не подтверждён',cancelled:'Исследование отменено',disabled:'Исследование пока недоступно'};if(status!=='completed')$('#multiRunStatus').textContent=round.researchCancelState==='cancellation_pending'?'Отмена запрошена; ждём подтверждения начатых шагов.':labels[round.researchStatus]||$('#multiRunStatus').textContent;}
    if(status==='ready'&&!round.researchCancelRequested&&!['cancelled','failed','unknown','disabled'].includes(round.researchStatus))nativeControlButton(panel,'Продолжить',()=>executeNativeMulti({...round,interrupted:false}),multiSending);
    if(round.researchMode&&(status==='ready'||status==='claimed'||round.researchCancelRequested&&['queued','running','unknown'].includes(round.researchStatus)))nativeControlButton(panel,round.researchCancelRequested?'Проверить отмену':'Остановить исследование',async()=>{if(!round.researchCancelRequested&&!confirm('Остановить исследование? Уже начатый запрос может быть оплачен.'))return;const client=sharedMulti,current=nativeMultiState;try{const r=await client.cancelResearch(round,true);if(sharedMulti!==client||nativeMultiState!==current)return;current.round=r;renderNativeRound(r);await refreshNativeMessages();}catch{if(sharedMulti===client&&nativeMultiState===current)toast('Остановка не подтверждена.');}});
    else if(status==='ready'||status==='claimed')nativeControlButton(panel,'Остановить',async()=>{const client=sharedMulti,current=nativeMultiState;try{const r=await client.control(round,'stop');if(sharedMulti!==client||nativeMultiState!==current)return;current.round=r;renderNativeRound(r);}catch{if(sharedMulti===client&&nativeMultiState===current)toast('Остановка не подтверждена.');}});
    if(round.canResume)nativeControlButton(panel,'Возобновить',()=>nativeAction(round,'resume'),multiSending);
    if(round.canRetry)nativeControlButton(panel,'Повторить участника',()=>nativeAction(round,'retry'),multiSending);
    if(round.canSkip)nativeControlButton(panel,'Пропустить участника',()=>nativeAction(round,'skip'),multiSending);
    if(round.canReconcile)nativeControlButton(panel,'Пропустить неподтверждённый ответ',()=>nativeAction(round,'reconcile'),multiSending);
  }
  async function nativeAction(round,action){
    if(multiSending)return;const confirmed=['retry','reconcile'].includes(action)?confirm(action==='retry'?'Запустить новый платный ответ участника?':'Пропустить неподтверждённый ответ и продолжить?'):true;if(!confirmed)return;
    const client=sharedMulti,current=nativeMultiState;multiSending=true;let next=null;
    try{const r=await client.control(round,action,confirmed);if(sharedMulti!==client||nativeMultiState!==current)return;current.round=r;if(r.status==='ready')next=r;else{renderNativeRound(r);await refreshNativeMessages();}}
    catch{if(sharedMulti===client&&nativeMultiState===current)toast('Сервер не подтвердил изменение раунда.');}
    finally{if(sharedMulti===client&&nativeMultiState===current){multiSending=false;renderNativeRound(current.round);}}
    if(next&&sharedMulti===client&&nativeMultiState===current)await executeNativeMulti(next);
  }
  function showNativeMessages(messages){
    const box=$('#multiMessages');box.replaceChildren();for(const m of messages)addMultiMessage(m.speaker||(m.role==='user'?'Ты':m.participant_id),m.content,m.role==='user'?'user':'assistant',m.attachments||[],m);
  }
  async function refreshNativeMessages(){const current=nativeMultiState;if(!current||current.legacy)return;const rows=await sharedMulti.restoreAll(current.chatId,current.branchId);if(nativeMultiState!==current)return;showNativeMessages(rows);}
  async function cancelNativePending(batch){
    if(multiSending||multiOpening||!confirm('Отменить эту загрузку и удалить уже подтверждённые файлы?'))return;
    const client=sharedMulti,owner=currentUser?.id;if(!client||!owner)return;
    multiSending=true;
    try{await client.cancelUpload(batch.chatId,batch.batch,true);if(sharedMulti!==client||currentUser?.id!==owner)return;
      if(nativeMultiState?.pending?.batch===batch.batch){nativeMultiState.pending=null;multiFiles.clear();multiControlsPanel();$('#multiRunStatus').textContent='Загрузка отменена.';}
      await loadSharedMultiList();toast('Загрузка отменена.');
    }catch(error){if(sharedMulti===client&&currentUser?.id===owner)toast(error.message||'Отмена не подтверждена.');}
    finally{if(sharedMulti===client&&currentUser?.id===owner){multiSending=false;await loadSharedMultiList();}}
  }
  function renderNativePending(batch){
    const panel=multiControlsPanel();
    $('#multiRunStatus').textContent=batch.state==='ready'?'Файлы загружены на сервер. Подтверди использование в следующем запросе.':batch.state==='cancelling'?'Отмена загрузки ещё проверяется.':'Незавершённая загрузка. Выбери те же файлы для продолжения или отмени загрузку.';
    const names=(batch.items||[]).map(i=>i.name).join(', ');if(names){const p=document.createElement('p');p.textContent='Файлы: '+names;panel.appendChild(p);}
    nativeControlButton(panel,'Отменить загрузку',()=>cancelNativePending(batch),multiSending);
  }
  async function loadSharedMultiList(){
    if(!sharedMulti||!currentUser)return;const client=sharedMulti,owner=currentUser.id,list=$('#multiChatList');
    try{
      const caps=await client.capabilities();
      const [native,legacy,pending,catalog]=await Promise.all([client.listAll(),supabase.from('multi_ai_chats').select('id,title,updated_at,selected_models,sequential_mode').eq('user_id',owner).order('updated_at',{ascending:false}),client.pendingUploads(),client.models().catch(()=>null)]);
      if(currentUser?.id!==owner||sharedMulti!==client||!sharedSync)return;if(legacy.error)throw Error('Legacy history unavailable');
      sharedMultiCaps=caps;renderMultiProjectAttachment();if(catalog){sharedMultiCatalog=catalog;renderNativeCatalog(catalog);}
      const nativeIds=new Set(native.map(x=>x.chat_id)),keys=new Set(native.map(x=>x.chat_id+':'+x.branch_id));
      sharedMultiRows=[...native.map(row=>({...row,pending:pending.find(b=>b.chatId===row.chat_id&&b.branchId===row.branch_id)||null})),...(legacy.data||[]).filter(x=>!nativeIds.has(x.id)).map(x=>({...x,chat_id:x.id,legacy:true})),...pending.filter(b=>!keys.has(b.chatId+':'+b.branchId)).map(b=>({chat_id:b.chatId,branch_id:b.branchId,title:'Незавершённая загрузка',pending:b,pendingOnly:true,participants:b.modelIds.map(modelId=>({modelId}))}))];
      list.replaceChildren();
      for(const row of sharedMultiRows){
        const el=document.createElement('div');el.className='multi-chat-row';
        nativeControlButton(el,(row.title||'Новый диалог')+(row.legacy?' · старая история':row.pending&&!row.pendingOnly?' · загрузка':''),()=>openSharedMulti(row),multiSending);
        if(row.legacy)nativeControlButton(el,'Подключить',()=>bindSharedMulti(row),multiSending);
        else if(row.pendingOnly)nativeControlButton(el,'Отменить загрузку',()=>cancelNativePending(row.pending),multiSending);
        else{
          if(row.pending)nativeControlButton(el,'Отменить загрузку',()=>cancelNativePending(row.pending),multiSending);
          nativeControlButton(el,'Название',async()=>{if(multiSending)return;const title=prompt('Новое название',row.title||'');if(!title?.trim())return;try{await client.rename(row.chat_id,title.trim().slice(0,120));await loadSharedMultiList();}catch{toast('Название не изменено.');}},multiSending);
          nativeControlButton(el,'×',async()=>{if(multiSending||!confirm('Удалить диалог и его файлы с сервера?'))return;multiSending=true;
            try{await client.remove([row.chat_id],true);if(sharedMulti!==client||currentUser?.id!==owner)return;if(currentMultiChatId===row.chat_id){currentMultiChatId=null;nativeMultiState=null;multiFiles.clear();$('#multiMessages').replaceChildren();multiControlsPanel();}toast('Диалог удалён.');}
            catch(error){if(sharedMulti===client&&currentUser?.id===owner)toast(error.message||'Удаление не подтверждено; проверь текущий раунд.');}
            finally{if(sharedMulti===client&&currentUser?.id===owner){multiSending=false;await loadSharedMultiList();}}
          },multiSending);
        }list.appendChild(el);
      }
      if(!sharedMultiRows.length)list.textContent='Пока нет сохранённых диалогов.';
    }catch{if(sharedMulti===client&&currentUser?.id===owner)list.textContent='Общий список Мульти-ИИ не подтверждён сервером.';}
  }
  async function bindSharedMulti(row){
    if(multiSending||multiOpening||!confirm('Подключить этот старый текстовый диалог к общей истории приложения без копирования сообщений?'))return false;
    try{const r=await sharedSync.bindMulti(row.chat_id,true);if(r.state!=='active'){toast('Этот диалог требует отдельной сверки. Исходная история сохранена.');return false;}await loadSharedMultiList();const mapped=sharedMultiRows.find(x=>!x.legacy&&x.chat_id===r.chatId&&x.branch_id===r.branchId);if(mapped)await openSharedMulti(mapped);return !!mapped;}catch{toast('Подключение не подтверждено.');return false;}
  }
  async function openSharedMulti(row){
    if(multiSending||multiOpening||!currentUser)return;
    const switched=currentMultiChatId!==row.chat_id||(!row.legacy&&nativeMultiState?.branchId!==row.branch_id);
    if(switched&&multiFiles.count()&&!confirm('Сбросить локально выбранные вложения при открытии другого диалога?'))return;
    if(switched){multiFiles.clear();multiProject=null;}multiOpening=true;renderMultiProjectAttachment();multiResearch.clear();const client=sharedMulti,owner=currentUser.id;
    try{
      if(row.legacy){await client.capabilities();const r=await supabase.from('multi_ai_messages').select('id,role,model_key,speaker,content,created_at,attachments,research_job_id,citations').eq('chat_id',row.chat_id).order('created_at',{ascending:true});if(r.error||currentUser?.id!==owner||sharedMulti!==client)throw Error('Legacy history unavailable');await client.capabilities();if(currentUser?.id!==owner||sharedMulti!==client)return;currentMultiChatId=row.chat_id;nativeMultiState={legacy:true,chatId:row.chat_id,row};const box=$('#multiMessages');box.replaceChildren();for(const m of r.data||[])addMultiMessage(m.speaker,m.content,m.role,m.attachments,m);const panel=multiControlsPanel();nativeControlButton(panel,'Подключить к общей истории',()=>bindSharedMulti(row));$('#multiRunStatus').textContent='Старая история сохранена. Для продолжения подключи её к общему серверному маршруту.';return;}
      currentMultiChatId=row.chat_id;const current={chatId:row.chat_id,branchId:row.branch_id,round:null,pending:row.pending||null,pendingOnly:row.pendingOnly===true};nativeMultiState=current;
      selectNativeModels(current.pending?.modelIds?.length?current.pending.modelIds:row.participants.map(p=>p.modelId));
      nativePreviousToggle().checked=row.share_previous!==false;
      if(row.pendingOnly){$('#multiMessages').replaceChildren();renderNativePending(row.pending);return;}
      await refreshNativeMessages();if(sharedMulti!==client||currentUser?.id!==owner||nativeMultiState!==current)return;
      if(row.round_id){const round=await client.status(row.round_id);if(sharedMulti!==client||currentUser?.id!==owner||nativeMultiState!==current)return;current.round=round;$("#multiAutoMode").checked=round.discussionMode!=='independent';renderNativeRound(round);}
      else{multiControlsPanel();$("#multiAutoMode").checked=true;$('#multiRunStatus').textContent='История доступна. Можно начать общий раунд.';}
      if(current.pending&&(!current.round||current.round.status==='completed'))renderNativePending(current.pending);
    }catch{if(sharedMulti===client&&currentUser?.id===owner)toast('Не удалось открыть серверную историю Мульти-ИИ.');}finally{if(sharedMulti===client&&currentUser?.id===owner){multiOpening=false;renderMultiProjectAttachment();}}
  }
  async function executeNativeMulti(round){
    if(multiSending||!nativeMultiState||!currentUser)return;
    const client=sharedMulti,owner=currentUser.id,current=nativeMultiState,isCurrent=()=>sharedMulti===client&&currentUser?.id===owner&&nativeMultiState===current;
    multiSending=true;const input=$('#multiMessageInput'),button=$('#multiChatForm button[type="submit"]');input.disabled=true;button.disabled=true;multiFiles.lock(true);multiResearch.lock(true);
    try{current.round=round;renderNativeRound(round);const result=await client.run(round,async r=>{if(!isCurrent())throw Error('Account changed');const before=current.round?.currentIndex;current.round=r;renderNativeRound(r);if(before!==r.currentIndex||!r.researchMode)await refreshNativeMessages();});if(!isCurrent())return;current.round=result;await refreshNativeMessages();}
    catch{if(isCurrent())toast('Раунд не подтверждён. Проверь состояние, не отправляй заново.');}
    finally{if(isCurrent()){multiSending=false;input.disabled=false;button.disabled=false;multiFiles.lock(false);multiResearch.lock(false);await loadSharedMultiList();if(isCurrent())renderNativeRound(current.round);}}
  }
  async function sendSharedMulti(prompt,models,sequential,requestedFiles){
    if(!sharedMulti||multiSending||multiOpening)return;
    const researchMode=multiResearch.mode(),project=multiProject;
    if(project&&(!sharedMultiCaps?.nativeProject||project.owner!==currentUser?.id||!workspaceEditable()||workspaceView.revision!==project.revision)){toast('Проект изменился. Выбери актуальную версию заново.');return;}
    if(project&&!confirm('Передать контекст проекта «'+project.name+'» выбранным моделям'+(project.selection?' — только выбранные материалы, записи памяти: '+project.selection.memoryIds.length:'')+'? В поиск попадёт только введённый запрос.'))return;
    if(researchMode!=='off'&&(!sharedMultiCaps?.nativeResearch||sharedMultiCaps.researchHistoryVersion!==1)){toast('Совместное исследование пока недоступно.');return;}
    if(researchMode!=='off'&&!confirm('Запустить одно общее интернет-исследование для выбранных моделей? В поисковую систему уйдёт только введённый запрос. Прикреплённые файлы используются выбранными моделями для ответов. Начатые платные шаги не повторяются автоматически.'))return;
    if(nativeMultiState?.legacy){if(!await bindSharedMulti(nativeMultiState.row))return;}
    if(nativeMultiState?.round&&['ready','claimed','stopped','settlement_unknown','receipt_unconfirmed'].includes(nativeMultiState.round.status)&&!(nativeMultiState.round.status==='stopped'&&nativeMultiState.round.researchStatus==='cancelled')){toast('Сначала продолжи или проверь прежний раунд.');return;}
    const client=sharedMulti,owner=currentUser?.id;if(!client||!owner)return;
    const previous=nativeMultiState,prior=nativePreviousToggle().checked,isOwner=()=>sharedMulti===client&&currentUser?.id===owner;
    const input=$('#multiMessageInput'),button=$('#multiChatForm button[type="submit"]');multiSending=true;input.disabled=true;button.disabled=true;multiFiles.lock(true);multiResearch.lock(true);renderMultiProjectAttachment();
    let next=null;
    try{
      const participants=client.participants(models);
      let pending=previous?.pending||null;
      if(previous&&!previous.legacy)pending=await client.uploadForBranch(previous.chatId,previous.branchId);
      if(!isOwner())return;
      if(pending?.state==='not_found')pending=null;
      const rich=requestedFiles||!!pending||!!project?.fileIds?.length;
      if(rich&&!sharedMultiCaps?.richAttachments){toast('Загрузка вложений Мульти-ИИ пока недоступна. Сохрани или отмени старую загрузку.');return;}
      if(pending?.state==='cancelling'){renderNativePending(pending);return;}
      const files=requestedFiles?[...await multiFiles.preparedFiles()]:[];if(requestedFiles&&!files.length)throw Error('Файлы не подготовлены. Выбери их снова.');if(project?.fileIds?.length){if(!confirm('Сохранить отдельные копии выбранных файлов в обсуждении? При удалении исходников копии останутся.'))return;files.push(...await sharedSync.projectCopyFiles(project,project.fileIds,'multi',true));}
      if(!isOwner())return;
      if(requestedFiles&&!files.length)throw Error('Файлы не подготовлены. Выбери их снова.');
      if(pending?.state==='prepared'&&!files.length){renderNativePending(pending);return;}
      const useExisting=pending?.state==='ready'&&confirm('Использовать загруженные ранее файлы: '+(pending.items||[]).map(i=>i.name).join(', ')+'?');
      if(pending?.state==='ready'&&!useExisting){renderNativePending(pending);return;}
      const args={...(previous&&!previous.legacy?{chatId:previous.chatId,branchId:previous.branchId}:{}),...(pending?.roundId?{roundId:pending.roundId}:{}),prompt,participants,sequential,sharePreviousRounds:prior};
      const round=project?await client.startProject({...args,project,projectConfirmed:true,mode:researchMode==='off'?null:researchMode,withFiles:rich,files,useExisting}):researchMode!=='off'?await client.startResearch({...args,mode:researchMode,confirmed:true,withFiles:rich,files,useExisting}):rich?await client.startWithFiles({...args,files,useExisting}):await client.start(args);
      if(!isOwner())return;
      if(round.uploadPending){
        const b=round.batch;if(b?.batch){currentMultiChatId=round.chatId;nativeMultiState={chatId:round.chatId,branchId:round.branchId,round:previous?.round||null,pending:b,pendingOnly:!previous||previous.pendingOnly===true};renderNativePending(b);}
        else toast('Загрузка не подтверждена. Проверь выбранные файлы и модели.');
        await loadSharedMultiList();return;
      }
      currentMultiChatId=round.chatId;nativeMultiState={chatId:round.chatId,branchId:round.branchId,round,pending:null,awaitingRich:rich&&!round.preparedConfirmed};
      if(!project&&!rich||round.preparedConfirmed){input.value='';if(rich)multiFiles.clear();if(project)multiProject=null;}renderMultiProjectAttachment();
      if(round.interrupted){renderNativeRound(round);await loadSharedMultiList();return;}next=round;
    }catch(error){if(isOwner()){toast(error.message||'Раунд не подтверждён.');if(project&&error.message?.includes('Проект изменился'))await loadProjectsAndTasks();}}
    finally{if(isOwner()){multiSending=false;input.disabled=false;button.disabled=false;multiFiles.lock(false);multiResearch.lock(false);renderMultiProjectAttachment();if(!next){await loadSharedMultiList();if(isOwner()){if(nativeMultiState?.pending)renderNativePending(nativeMultiState.pending);else if(nativeMultiState?.round)renderNativeRound(nativeMultiState.round);}}}}
    if(next&&isOwner())await executeNativeMulti(next);
  }

  // Generate one reply per participant; a provider failure never discards other replies.
  async function runMultiDiscussion(chatId, models, sequential, prompt, researchId = null, answerRequestId = null) {
    const history = multiHistoryCache.get(chatId) || [];
    const rows = new Map();
    for (const model of models) {
      const row = addMultiMessage(modelLabels[model], "Ожидает очереди…");
      $("button", row).disabled = true;
      row.classList.add("is-pending"); rows.set(model, row);
    }
    const results = await workflows.runDiscussion({
      models, sequential, history, prompt, names: modelLabels,
      generate: (model, messages) => genapi.chat(model, messages,{researchId,answerRequestId}),
      onResult: async message => {
        const cachedMessage = { ...message, saved: false };
        history.push(cachedMessage);
        await saveMultiMessage(chatId, message.role, message.speaker, message.content, message.model_key,[],...(message.research_job_id?[{research_job_id:message.research_job_id,citations:message.citations||[]}]:[]));
        cachedMessage.saved = true;
      },
      onState: (model, state, result) => {
        const row = rows.get(model);
        const content = $(".multi-message-content", row);
        if (state === "running") { content.textContent = "Получаем ответ GenAPI…"; $("#multiRunStatus").textContent = "Отвечает " + modelLabels[model] + "…"; return; }
        row.classList.remove("is-pending");
        if (state === "success") {
          content.textContent = result.message.content;
          researchUI?.renderAnswer(result.message,content);
          $("button", row).disabled = false;
          if (!result.saved) {
            const warning = document.createElement("small"); warning.className = "workflow-error";
            warning.textContent = "Ответ получен, но не сохранён. Скопируй его перед закрытием страницы."; row.appendChild(warning);
          }
        } else { row.classList.add("workflow-error"); content.textContent = result.error; }
      }
    });
    const success = results.filter(result => result.status === "success").length;
    const unsaved = history.some(message => message.saved === false);
    $("#multiRunStatus").textContent = "Получено ответов: " + success + " из " + models.length + ". " +
      (unsaved ? "Есть несохранённые ответы — скопируй их перед закрытием страницы." : "История сохранена.") +
      (success < models.length ? " Неудавшиеся запросы автоматически не повторяются." : "");
  }

  $("#multiChatForm").addEventListener("submit", async (event) => {
    event.preventDefault();
    if (multiSending || multiOpening) return;

    const input = $("#multiMessageInput");
    const requestedFiles = multiFiles.count() > 0;
    let prompt;
    try { prompt = workflows.validatePrompt(input.value.trim() || (multiFiles.count() ? "Проанализируй прикреплённые файлы." : "")); } catch (error) { toast(error.message); return; }
    if(multiResearch.mode()!=="off"&&prompt.length>500){toast("Для интернет-поиска сократи запрос до 500 символов.");return;}

    if (!prompt) {
      toast("Сначала напиши сообщение для общего чата.");
      input.focus();
      return;
    }

    if (!currentUser) {
      toast("Войди в аккаунт, чтобы сохранять историю Мульти-ИИ.");
      window.location.href = "auth.html";
      return;
    }

    const selectedModels = $$(
      'input[name="multiModel"]:checked'
    ).map(input => input.value);

    if (!selectedModels.length) {
      toast("Выбери хотя бы одного участника.");
      return;
    }

    const sequential = $("#multiAutoMode").checked;
    if(sharedRequested){await sendSharedMulti(prompt,selectedModels,sequential,requestedFiles);return;}
    const sendButton = $("#multiChatForm button[type='submit']");

    multiSending = true;
    multiFiles.lock(true);
    multiResearch.lock(true);
    const controls = [...$$('input[name="multiModel"]'), $("#multiAutoMode"), $("#newMultiChatBtn"), $("#deleteAllMultiChatsBtn")];
    controls.forEach(control => { control.disabled = true; });
    $("#multiRunStatus").textContent = "Сохраняем запрос…";
    input.disabled = true;
    sendButton.disabled = true;

    try {
      await multiFiles.ready();
      if (requestedFiles && !multiFiles.count()) throw new Error("Не удалось подготовить вложения. Выбери файлы снова.");
      // Создаём новый диалог при первом сообщении
      if (!currentMultiChatId) {
        await createMultiChat(prompt, selectedModels, sequential);
      } else {
        await updateMultiChat(selectedModels, sequential);
      }

      const operationChatId = currentMultiChatId;
      const files = await multiFiles.upload(currentUser.id, "multi", operationChatId);
      const messageId=crypto.randomUUID();
      // Сохраняем сообщение пользователя
      await saveMultiMessage(
        operationChatId,
        "user",
        "Ты",
        prompt,
        null,
        files,
        {id:messageId}
      );

      const history = multiHistoryCache.get(operationChatId) || [];
      const userMessage={ id:messageId,role: "user", speaker: "Ты", content: prompt, saved: true, attachments: files };
      history.push(userMessage);
      multiHistoryCache.set(operationChatId, history);
      addMultiMessage("Ты", prompt, "user", files);
      multiFiles.clear();
      input.value = "";
      const researchId=await multiResearch.prepare({userId:currentUser.id,chatId:operationChatId,messageId,prompt,onCreated:async id=>{const {error}=await supabase.from("multi_ai_messages").update({research_job_id:id}).eq("id",messageId).eq("chat_id",operationChatId);if(error)throw new Error("Не удалось связать исследование с сообщением.");userMessage.research_job_id=id;}});

      // Сохраняем ответы выбранных моделей
      await runMultiDiscussion(
        operationChatId,
        selectedModels,
        sequential,
        prompt,
        researchId,
        messageId
      );
      await loadMultiChatList();
      
    } catch (error) {
      console.error("Ошибка Мульти-ИИ:", error);
      $("#multiRunStatus").textContent = error.message || "Не удалось выполнить запрос Мульти-ИИ.";
      toast(error.message || "Не удалось выполнить запрос Мульти-ИИ.");
    } finally {
      multiSending = false;
      multiFiles.lock(false);
      multiResearch.lock(false);
      controls.forEach(control => { control.disabled = false; });
      input.disabled = false;
      sendButton.disabled = false;
      input.focus();
    }
  });
    function workspaceEditable(){return sharedRequested&&workspaceClient&&workspaceState==="ready"&&!workspacePending&&!workspaceBusy&&workspaceView!=null;}
  function workspaceResult(view){
    workspaceView=view;
    projects=view?view.payload.projects.map(p=>({...p,desc:p.description})):[];
    tasks=view?view.payload.tasks.map(t=>({...t,project_id:t.projectId,desc:t.description})):[];
    if(workspaceTaskFilter!=="all"&&workspaceTaskFilter!=="personal"&&!projects.some(p=>p.id===workspaceTaskFilter))workspaceTaskFilter="all";
    renderProjects();renderTasks();
  }
  function workspaceStatus(){
    if(!sharedRequested)return;
    for(const [id,anchor] of [["workspaceProjectsStatus","#projectGrid"],["workspaceTasksStatus","#taskList"]]){
      let bar=$("#"+id);if(!bar){bar=document.createElement("div");bar.id=id;bar.className="workflow-status workspace-toolbar";$(anchor).before(bar);}
      bar.replaceChildren();
      const p=document.createElement("span");p.textContent=workspacePending?"Изменение не подтверждено сервером. Проверь квитанцию перед новым действием.":workspaceState==="ready"&&workspaceView?"Общее облачное хранилище · версия "+workspaceView.revision:workspaceState==="not_enabled"?"Общее хранилище ещё не включено. Старые серверные данные не изменяются.":workspaceState==="loading"?"Проверяем общее хранилище…":"Серверное состояние не подтверждено. Обнови данные; запись заблокирована.";bar.append(p);
      const add=(name,action,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=name;b.disabled=disabled;b.addEventListener("click",action);bar.append(b);};
      add("Обновить",()=>loadProjectsAndTasks(),workspaceBusy||!workspaceClient);
      if(workspacePending)add("Проверить квитанцию",()=>loadProjectsAndTasks(),workspaceBusy||!workspaceClient);
      if(workspacePending)add("Снять блок после проверки",async()=>{if(!confirm("Проверить квитанцию ещё раз и снять локальный блок, если сервер не подтвердил операцию? Запрос не будет повторён. Проверь список перед новым действием."))return;
        const c=workspaceClient,owner=currentUser?.id;if(!c||!owner||workspaceBusy)return;workspaceBusy=true;workspaceStatus();try{const r=await c.releasePending(true);if(workspaceClient!==c||currentUser?.id!==owner)return;workspacePending=r.pending;workspaceState="ready";workspaceResult(r.view);}catch{if(workspaceClient===c&&currentUser?.id===owner)toast("Квитанция не подтверждена.");}finally{if(workspaceClient===c&&currentUser?.id===owner){workspaceBusy=false;renderProjects();renderTasks();}}
      },workspaceBusy);
      if(id==="workspaceProjectsStatus")add(workspaceShowArchived?"Показать активные проекты":"Показать архив",()=>{workspaceShowArchived=!workspaceShowArchived;renderProjects();},false);
    }
    $("#addProject").disabled=!workspaceEditable();$("#addTask").disabled=!workspaceEditable();
  }
  async function workspaceChange(expected,op,success="Изменения сохранены."){
    const c=workspaceClient,owner=currentUser?.id;if(!workspaceEditable()||!c||!owner){toast("Сначала подтверди серверные данные.");return false;}
    workspaceBusy=true;workspaceStatus();
    try{
      const r=await c.mutate(expected,op);if(workspaceClient!==c||currentUser?.id!==owner)return false;
      workspacePending=r.pending===true;
      if(["saved","replayed"].includes(r.state)){workspaceState="ready";workspaceResult(r.view);toast(success);return true;}
      workspaceState=r.state==="project_files_pending"?"ready":r.state==="conflict"?"refresh_required":workspacePending?"ready":"refresh_required";workspaceResult(r.view);
      toast(r.state==="project_files_pending"?"Сначала удали файлы проекта из облачного хранилища.":r.state==="receipt_unconfirmed"?"Операция не подтверждена. Не отправляй её заново.":r.state==="conflict"?"Данные изменились на другом устройстве. Обнови и проверь черновик.":"Изменение не сохранено. Проверь данные.");return false;
    }catch{if(workspaceClient===c&&currentUser?.id===owner){workspaceState="refresh_required";try{workspacePending=c.hasPending();}catch{}toast("Сервер не подтвердил действие. Сначала обнови данные.");}return false;}
    finally{if(workspaceClient===c&&currentUser?.id===owner){workspaceBusy=false;renderProjects();renderTasks();}}
  }
  async function showProjectFiles(project){
    if(!workspaceEditable()||!sharedSync||!currentUser)return;
    const transport=sharedSync,owner=currentUser.id,token=crypto.randomUUID(),dialog=$("#appDialog");
    try{const [{createCanonicalProjectFilesClient},{createProjectFilesPanel}]=await Promise.all([import("./shared-project-files-client.mjs"),import("./shared-project-files-ui.mjs")]);if(sharedSync!==transport||currentUser?.id!==owner||!projects.some(x=>x.id===project.id)||dialog.open)return;
      openDialog("Файлы проекта: "+project.name,"Файлы доступны с других устройств после подтверждения сервером. В ИИ они не отправляются автоматически.","Закрыть",()=>{});
      dialog.dataset.projectFiles=token;const root=$("#dialogFields"),alive=()=>dialog.open&&dialog.dataset.projectFiles===token&&sharedSync===transport&&currentUser?.id===owner;
      const panel=createProjectFilesPanel({root,client:createCanonicalProjectFilesClient(transport,{owner,project:project.id}),isCurrent:alive,onRevision:async revision=>{if(alive()&&workspaceView?.revision!==revision)await loadProjectsAndTasks();}});
      dialog.addEventListener("close",()=>{if(dialog.dataset.projectFiles===token){panel.close();delete dialog.dataset.projectFiles;}},{once:true});await panel.refresh();
    }catch{if(sharedSync===transport&&currentUser?.id===owner)toast("Файлы проекта пока недоступны.");}
  }
  async function showProjectMemory(project){
    if(!workspaceEditable()||!sharedSync||!currentUser)return;
    const transport=sharedSync,owner=currentUser.id,token=crypto.randomUUID(),dialog=$("#appDialog");
    try{const [{createCanonicalProjectMemoryClient},{createProjectMemoryPanel}]=await Promise.all([import("./shared-project-memory-client.mjs"),import("./shared-project-memory-ui.mjs")]);if(sharedSync!==transport||currentUser?.id!==owner||!projects.some(x=>x.id===project.id)||dialog.open)return;
      openDialog("Память проекта: "+project.name,"Записи хранятся приватно в облаке. В модель они попадут только после отдельного выбора контекста.","Закрыть",()=>{});
      dialog.dataset.projectMemory=token;const root=$("#dialogFields"),alive=()=>dialog.open&&dialog.dataset.projectMemory===token&&sharedSync===transport&&currentUser?.id===owner;
      const panel=createProjectMemoryPanel({root,client:createCanonicalProjectMemoryClient(transport,{owner,project:project.id}),isCurrent:alive,onRevision:async revision=>{if(alive()&&workspaceView?.revision!==revision)await loadProjectsAndTasks();}});
      await panel.refresh();
    }catch{if(sharedSync===transport&&currentUser?.id===owner)toast("Память проекта пока недоступна.");}
  }
  function workspaceProjectDialog(p=null){
    if(!workspaceEditable()){toast("Общее хранилище недоступно.");return;}
    const base=workspaceView.revision,id=p?.id||crypto.randomUUID();
    openDialog(p?"Проект":"Новый проект",p?"Изменения будут сохранены в общем хранилище сайта и приложения.":"Создай проект в общем облачном хранилище.","Сохранить",async()=>{
      const name=$("#workspaceName")?.value.trim();if(!name){toast("Укажи название проекта.");return false;}
      const patch={name,description:$("#workspaceDescription").value,notes:$("#workspaceNotes").value,instructions:$("#workspaceInstructions").value};
      return workspaceChange(base,{action:p?"project_patch":"project_create",id,patch},"Проект сохранён.");
    },[{id:"workspaceName",label:"Название",value:p?.name||"",maxLength:200},{id:"workspaceDescription",label:"Описание",value:p?.description||"",multiline:true,maxLength:8000},{id:"workspaceNotes",label:"Заметки",value:p?.notes||"",multiline:true,maxLength:8000},{id:"workspaceInstructions",label:"Инструкции для ИИ",value:p?.instructions||"",multiline:true,maxLength:8000}]);
  }
  function workspaceTaskDialog(task=null,projectId=null){
    if(!workspaceEditable()){toast("Общее хранилище недоступно.");return;}
    const base=workspaceView.revision,id=task?.id||crypto.randomUUID(),options=[{value:"",label:"Без проекта"},...projects.map(p=>({value:p.id,label:p.name+(p.archived?" (архив)":"")}))];
    openDialog(task?"Задача":"Новая задача","Задача появится в общем хранилище.","Сохранить",async()=>{
      const title=$("#workspaceTaskTitle")?.value.trim();if(!title){toast("Укажи название задачи.");return false;}
      const patch={title,description:$("#workspaceTaskDesc").value,projectId:$("#workspaceTaskProject").value||null,priority:Number($("#workspaceTaskPriority").value),deadline:$("#workspaceTaskDeadline").value||null};
      return workspaceChange(base,{action:task?"task_patch":"task_create",id,patch},"Задача сохранена.");
    },[{id:"workspaceTaskTitle",label:"Название",value:task?.title||"",maxLength:200},{id:"workspaceTaskDesc",label:"Описание",value:task?.description||"",multiline:true,maxLength:8000},{id:"workspaceTaskProject",label:"Проект",value:task?.project_id||projectId||"",options},{id:"workspaceTaskPriority",label:"Приоритет",value:String(task?.priority??1),options:[{value:"0",label:"Низкий"},{value:"1",label:"Обычный"},{value:"2",label:"Высокий"},{value:"3",label:"Критический"}]},{id:"workspaceTaskDeadline",label:"Срок",type:"date",value:task?.deadline||""}]);
  }

  // Загружаем проекты и задачи пользователя из Supabase
  async function loadProjectsAndTasks() {
    if (!currentUser) return;
    if(sharedRequested){
      const c=workspaceClient,owner=currentUser.id;if(!c||workspaceBusy){workspaceStatus();return;}
      workspaceBusy=true;workspaceState=workspaceView?"refresh_required":"loading";workspaceStatus();
      try{const r=await c.load();if(workspaceClient!==c||currentUser?.id!==owner)return;workspacePending=r.pending===true;workspaceState=r.state;workspaceResult(r.view);}
      catch{if(workspaceClient===c&&currentUser?.id===owner){workspaceState="refresh_required";try{workspacePending=c.hasPending();}catch{};}}
      finally{if(workspaceClient===c&&currentUser?.id===owner){workspaceBusy=false;renderProjects();renderTasks();}}return;
    }

    const { data: projectRows, error: projectError } = await supabase
      .from("ai_projects")
      .select("*")
      .eq("user_id", currentUser.id)
      .order("created_at", { ascending: false });

    if (projectError) {
      console.error("Ошибка загрузки проектов:", projectError);
      toast("Не удалось загрузить проекты.");
      return;
    }

    const { data: taskRows, error: taskError } = await supabase
      .from("ai_tasks")
      .select("*")
      .eq("user_id", currentUser.id)
      .order("created_at", { ascending: false });

    if (taskError) {
      console.error("Ошибка загрузки задач:", taskError);
      toast("Не удалось загрузить задачи.");
      return;
    }

    projects = (projectRows || []).map(p => ({
      ...p,
      desc: p.description || ""
    }));

    tasks = (taskRows || []).map(t => ({
      ...t,
      desc: t.description || ""
    }));

    renderProjects();
    renderTasks();
  }

  // Отрисовка проектов
  const renderProjects = () => {
    const grid = $("#projectGrid");
    grid.innerHTML = "";

    projects.filter(p=>!sharedRequested||p.archived===workspaceShowArchived).forEach(p => {
      const card = document.createElement("article");
      card.className = "project-card";

      const taskCount = tasks.filter(t => t.project_id === p.id).length;

      const icon=document.createElement("div");icon.className="project-icon "+(["purple-bg","blue-bg","green-bg","pink-bg","orange-bg","cyan-bg"].includes(p.color)?p.color:"purple-bg");icon.textContent=p.icon||"✧";
      const badge=document.createElement("span");badge.className="project-state"+(p.state==="Идея"?" quiet-state":"");badge.textContent=p.archived?"В архиве":p.state||"В работе";
      const title=document.createElement("h3");title.textContent=p.name;
      const desc=document.createElement("p");desc.textContent=p.desc||"";
      const meta=document.createElement("div");meta.className="project-meta";
      for(const value of [sharedRequested?"◷ Облако":"◷ Supabase",taskCount+" задач"]){const span=document.createElement("span");span.textContent=value;meta.append(span);}
      const open=document.createElement("button");open.type="button";open.className="text-action";open.textContent="Открыть проект →";
      open.addEventListener("click",()=>sharedRequested&&workspaceEditable()?workspaceProjectDialog(p):openDialog(p.name,[p.desc||"Описание проекта не указано.",p.notes?"Заметки: "+p.notes:"",p.instructions?"Инструкции для ИИ: "+p.instructions:""].filter(Boolean).join("\n\n"),"Понятно",()=>{}));
      card.append(icon,badge,title,desc,meta,open);
      if(sharedRequested){
        const actions=document.createElement("div");actions.className="workflow-actions";
        const add=(name,action,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=name;b.disabled=disabled;b.addEventListener("click",action);actions.append(b);};
        add("Задачи проекта",()=>{workspaceTaskFilter=p.id;go("tasks");renderTasks();});
        add("Память проекта",()=>showProjectMemory(p),!workspaceEditable());
        add("Файлы проекта",()=>showProjectFiles(p),!workspaceEditable());
        add("Обсудить с ИИ",()=>{if(chatSending)return;newChat();void chooseChatProject(p.id);},!workspaceEditable()||chatSending);
        add("Чаты проекта",()=>showLinkedProjectChats(p),!workspaceEditable()||chatSending);
        add("Обсудить в Мульти-ИИ",()=>{if(multiSending||multiOpening)return;go("multi");void chooseMultiProject(p.id);},!workspaceEditable()||multiSending||multiOpening);
        add("Мульти-ИИ проекта",()=>showLinkedNativeProjectChats(p),!workspaceEditable()||multiSending||multiOpening);
        add("Добавить задачу",()=>workspaceTaskDialog(null,p.id),!workspaceEditable());
        add(p.archived?"Вернуть из архива":"Архивировать",()=>workspaceChange(workspaceView.revision,{action:"project_patch",id:p.id,patch:{archived:!p.archived}}),!workspaceEditable());
        add("Удалить",()=>{if(confirm("Удалить проект и его записи памяти? Связанные задачи останутся в личном списке, старые сообщения не изменятся."))void workspaceChange(workspaceView.revision,{action:"project_delete",id:p.id,confirmed:true},"Проект удалён.");},!workspaceEditable());
        const order=projects.map(x=>x.id),at=order.indexOf(p.id);
        for(const [label,step] of [["↑",-1],["↓",1]])add(label,()=>{const ids=[...order];[ids[at],ids[at+step]]=[ids[at+step],ids[at]];void workspaceChange(workspaceView.revision,{action:"project_reorder",ids});},!workspaceEditable()||at+step<0||at+step>=order.length);
        card.append(actions);
      }

      grid.appendChild(card);
    });

    const add = document.createElement("button");
    add.className = "add-project-card";
    add.innerHTML = "<span>＋</span><strong>Создать проект</strong><small>Начни с чистого листа</small>";
    add.addEventListener("click", createProject);if(sharedRequested)add.disabled=!workspaceEditable();
    grid.appendChild(add);workspaceStatus();
  };

  // Создание проекта в Supabase
  function createProject() {
    if(sharedRequested){workspaceProjectDialog();return;}
    openDialog(
      "Новый проект",
      "Дай проекту название и коротко опиши цель.",
      "Создать",
      async () => {
        if (!currentUser) {
          toast("Войди в аккаунт.");
          return false;
        }

        const name = $("#fieldName")?.value.trim();
        const desc = $("#fieldDesc")?.value.trim();

        if (!name) {
          toast("Укажи название проекта.");
          return false;
        }

        const { data, error } = await supabase
          .from("ai_projects")
          .insert({
            user_id: currentUser.id,
            name,
            description: desc || "Новый проект без описания.",
            state: "В работе",
            icon: "✧",
            color: "purple-bg"
          })
          .select()
          .single();

        if (error) {
          console.error("Ошибка создания проекта:", error);
          toast("Не удалось создать проект.");
          return false;
        }

        projects.unshift({
          ...data,
          desc: data.description || ""
        });

        renderProjects();
        renderTasks();
        toast("Проект сохранён.");
        return true;
      },
      [
        {
          id: "fieldName",
          label: "Название проекта",
          placeholder: "Например, мой первый сайт"
        },
        {
          id: "fieldDesc",
          label: "Описание",
          placeholder: "Чего хочешь добиться?"
        }
      ]
    );
  }

  $("#addProject").addEventListener("click", createProject);
  $("#addProjectCard").addEventListener("click", createProject);

  // Отрисовка задач
  const renderTasks = () => {
    const list = $("#taskList");
    list.innerHTML = "";

    const filter = $("#taskFilter").value;
    if(sharedRequested){let select=$("#workspaceProjectTaskFilter");if(!select){select=document.createElement("select");select.id="workspaceProjectTaskFilter";select.setAttribute("aria-label","Проект задачи");$("#taskFilter").after(select);select.addEventListener("change",()=>{workspaceTaskFilter=select.value;renderTasks();});}select.replaceChildren();for(const [v,label] of [["all","Все проекты"],["personal","Личные задачи"],...projects.map(p=>[p.id,p.name])]){const opt=document.createElement("option");opt.value=v;opt.textContent=label;select.append(opt);}select.value=workspaceTaskFilter;}

    tasks
      .filter(t=>!sharedRequested||workspaceTaskFilter==="all"||(workspaceTaskFilter==="personal"?t.project_id===null:t.project_id===workspaceTaskFilter))
      .filter(t =>
        filter === "all" ||
        (filter === "done" ? t.done : !t.done)
      )
      .forEach(t => {
        const row = document.createElement("div");
        row.className = "task-row" + (t.done ? " completed" : "") + (sharedRequested?" workspace-task-row":"");

        const check = document.createElement("input");
        check.type = "checkbox";
        check.className = "task-check";
        check.checked = t.done;
        check.setAttribute("aria-label", "Отметить задачу выполненной");if(sharedRequested)check.disabled=!workspaceEditable();

        check.addEventListener("change", async () => {
          if (!currentUser) return;

          if(sharedRequested){const done=check.checked;check.checked=t.done;await workspaceChange(workspaceView?.revision,{action:"task_patch",id:t.id,patch:{done}});return;}
          const previousValue = t.done;
          t.done = check.checked;
          check.disabled = true;

          const { error } = await supabase
            .from("ai_tasks")
            .update({
              done: t.done,
              updated_at: new Date().toISOString()
            })
            .eq("id", t.id)
            .eq("user_id", currentUser.id);

          check.disabled = false;

          if (error) {
            console.error("Ошибка обновления задачи:", error);
            t.done = previousValue;
            toast("Не удалось обновить задачу.");
          }

          renderTasks();
        });

        const copy = document.createElement("div");
        copy.className = "task-copy";

        const title = document.createElement("strong");
        title.textContent = t.title;

        const desc = document.createElement("p");
        desc.textContent = t.desc || "Без описания";

        copy.append(title, desc);

        const tag = document.createElement("span");
        tag.className = "task-tag" + (t.done ? " done-tag" : "");
        tag.textContent = t.done ? "Готово" : (t.tag || "Новая");

        row.append(check, copy, tag);
        if(sharedRequested){
          const details=document.createElement("small");const p=projects.find(x=>x.id===t.project_id);details.textContent=[p?.name||"Личная задача",["Низкий","Обычный","Высокий","Критический"][t.priority],t.deadline].filter(Boolean).join(" · ");copy.append(details);
          const actions=document.createElement("div");actions.className="workflow-actions";
          const add=(name,action,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=name;b.disabled=disabled;b.addEventListener("click",action);actions.append(b);};
          add("Изменить",()=>workspaceTaskDialog(t),!workspaceEditable());
          add("Удалить",()=>{if(confirm("Удалить задачу с сервера?"))void workspaceChange(workspaceView.revision,{action:"task_delete",id:t.id,confirmed:true},"Задача удалена.");},!workspaceEditable());
          const order=tasks.filter(x=>x.project_id===t.project_id).map(x=>x.id),at=order.indexOf(t.id);
          for(const [label,step] of [["↑",-1],["↓",1]])add(label,()=>{const ids=[...order];[ids[at],ids[at+step]]=[ids[at+step],ids[at]];void workspaceChange(workspaceView.revision,{action:"task_reorder",projectId:t.project_id,ids});},!workspaceEditable()||at+step<0||at+step>=order.length);
          row.append(actions);
        }
        list.appendChild(row);
      });

    const done = tasks.filter(t => t.done).length;

    $("#taskTotal").textContent = tasks.length;
    $("#taskActive").textContent = tasks.length - done;
    $("#taskDone").textContent = done;

    const percent = tasks.length
      ? Math.round(done / tasks.length * 100)
      : 0;

    $("#taskProgress").textContent = percent + "%";
    $("#taskProgressBar").style.width = percent + "%";

    if (!list.children.length) {
      const p = document.createElement("p");
      p.style.color = "var(--muted)";
      p.textContent = "В этой категории пока нет задач.";
      list.appendChild(p);
    }
    workspaceStatus();
  };

  $("#taskFilter").addEventListener("change", renderTasks);

  // Создание задачи в Supabase
  $("#addTask").addEventListener("click", () => {
    if(sharedRequested){workspaceTaskDialog(null,workspaceTaskFilter!=="all"&&workspaceTaskFilter!=="personal"?workspaceTaskFilter:null);return;}
    openDialog(
      "Новая задача",
      "Добавь небольшой следующий шаг.",
      "Добавить",
      async () => {
        if (!currentUser) {
          toast("Войди в аккаунт.");
          return false;
        }

        const title = $("#fieldName")?.value.trim();
        const desc = $("#fieldDesc")?.value.trim();

        if (!title) {
          toast("Укажи название задачи.");
          return false;
        }

        const { data, error } = await supabase
          .from("ai_tasks")
          .insert({
            user_id: currentUser.id,
            title,
            description: desc || "Без описания",
            done: false,
            tag: "Новая"
          })
          .select()
          .single();

        if (error) {
          console.error("Ошибка создания задачи:", error);
          toast("Не удалось сохранить задачу.");
          return false;
        }

        tasks.unshift({
          ...data,
          desc: data.description || ""
        });

        renderTasks();
        renderProjects();
        toast("Задача сохранена.");
        return true;
      },
      [
        {
          id: "fieldName",
          label: "Название задачи",
          placeholder: "Что нужно сделать?"
        },
        {
          id: "fieldDesc",
          label: "Описание",
          placeholder: "Необязательно"
        }
      ]
    );
  });
  function openDialog(title,text,confirmLabel,onConfirm,fields=[]){
    const d=$("#appDialog");delete d.dataset.projectMemory;delete d.dataset.projectFiles;$("#dialogTitle").textContent=title;$("#dialogText").textContent=text;$("#dialogConfirm").textContent=confirmLabel;const box=$("#dialogFields");box.innerHTML="";
    fields.forEach(f=>{const wrap=document.createElement("div");wrap.className="dialog-field";const label=document.createElement("label");label.textContent=f.label;label.htmlFor=f.id;const input=document.createElement(f.options?"select":f.multiline?"textarea":"input");input.id=f.id;if(f.options){for(const item of f.options){const opt=document.createElement("option");opt.value=item.value;opt.textContent=item.label;input.append(opt);}}else{input.placeholder=f.placeholder||"";if(f.multiline)input.rows=3;else if(f.type)input.type=f.type;if(f.maxLength)input.maxLength=f.maxLength;}if(f.value!=null)input.value=f.value;wrap.append(label,input);box.appendChild(wrap);});
        $("#dialogConfirm").onclick = async (e) => {
      e.preventDefault();
      const button = $("#dialogConfirm");
      button.disabled = true;

      try {
        const result = await onConfirm?.();
        if (result !== false) d.close();
      } catch (error) {
        console.error("Ошибка выполнения действия:", error);
        toast("Произошла ошибка. Попробуй ещё раз.");
      } finally {
        button.disabled = false;
      }
    };

    d.showModal();

    setTimeout(() => {
      if (fields.length) {
        $("#" + fields[0].id)?.focus();
      }
    }, 50);
  }

  $$(".provider-detail").forEach(b=>b.addEventListener("click",()=>openDialog(b.dataset.provider,"Запросы выполняются через GenAPI. Доступ проверяется сервером; использование расходует баланс владельца GenAPI.","Понятно",()=>{})));
  $("#futureProvider").addEventListener("click",()=>toast("Новые провайдеры добавим отдельными модулями."));
  $("#themeToggle").addEventListener("click",()=>{document.body.classList.toggle("light-theme");save("aistudio_light",document.body.classList.contains("light-theme"));});
  if(read("aistudio_light",false))document.body.classList.add("light-theme");
  $("#compactToggle").addEventListener("change",e=>{document.body.classList.toggle("compact-mode",e.target.checked);save("aistudio_compact",e.target.checked);});
  $("#confirmClear").addEventListener("change",e=>save("aistudio_confirm_clear",e.target.checked));
  $("#compactToggle").checked=read("aistudio_compact",false);document.body.classList.toggle("compact-mode",$("#compactToggle").checked);
  $("#confirmClear").checked=read("aistudio_confirm_clear",true);
  $("#helpButton").addEventListener("click",()=>openDialog("Как пользоваться AI Studio","Чат, сравнение и Мульти-ИИ используют GenAPI после настройки серверной функции. История сохраняется в Supabase. Медиа-инструменты находятся в разделе моделей. Каждый запуск расходует средства GenAPI.","Понятно",()=>{}));
  $("#feedbackButton").addEventListener("click",()=>openDialog("Твоя заметка","Запиши идею или недостающую функцию — пока заметка никуда не отправляется.","Сохранить локально",()=>{
    const text=$("#fieldNote")?.value.trim();if(!text){toast("Напиши заметку.");return false;}const notes=read("aistudio_notes",[]);notes.push({text,date:new Date().toLocaleString("ru-RU")});save("aistudio_notes",notes);toast("Заметка сохранена в этом браузере.");return true;
  },[{id:"fieldNote",label:"Что стоит улучшить?",placeholder:"Хочу добавить…",multiline:true}]));
  $("#profileButton").addEventListener("click", () => {
    window.location.href = currentUser ? "profile.html" : "auth.html";
  });
  async function initChats() {
  try {
    const { data: sessionData, error: sessionError } =
      await supabase.auth.getSession();

    if (sessionError) throw sessionError;

    const session = sessionData.session;

    if (!session || !session.user) {
      window.location.href = "auth.html";
      return;
    }

    const { data: assurance, error: assuranceError } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
    if (assuranceError) throw assuranceError;
    if (assurance.nextLevel === "aal2" && assurance.currentLevel !== "aal2") { window.location.href = "auth.html"; return; }
    currentUser = session.user;
    renderSidebarProfile(currentUser);
    if(sharedRequested){
      if(CHAT_PROFILE_CANDIDATE||CHAT_MEMORY_CANDIDATE||BRANCH_MEMORY_UI_CANDIDATE||BRANCH_WRITE_UI_CANDIDATE||MULTI_MEMORY_UI_CANDIDATE)chatSettingsModule=await import('./chat-settings-client.mjs');
      if(MULTI_MEMORY_UI_CANDIDATE)multiMemoryModule=await import('./multi-participant-memory-client.mjs');
      if(BRANCH_PICKER_CANDIDATE)branchPickerModule=await import('./chat-branch-client.mjs');
      const {createSharedHistoryClient}=await import('./shared-history-client.mjs');
      const {createNativeMultiClient}=await import('./shared-native-multi-client.mjs');
      const {createCanonicalWorkspaceClient}=await import('./shared-workspace-client.mjs');
      sharedSync=await createSharedHistoryClient(supabase,{enabled:true,onInvalidate:()=>{clearChatSettings();closeNormalGallery();resetComparison(true);chatProject=null;multiProject=null;workspaceClient=null;workspaceView=null;workspaceState='refresh_required';workspacePending=false;workspaceBusy=false;projects=[];tasks=[];if($('#appDialog').open)$('#appDialog').close();renderProjects();renderTasks();chats=[];activeChatId=null;sharedMultiRows=[];sharedMultiCaps=null;sharedMultiCatalog=[];nativeMultiState=null;currentMultiChatId=null;multiSending=false;multiOpening=false;multiFiles.clear();multiFiles.lock(false);multiResearch.lock(false);$('#multiMessageInput').disabled=false;$('#multiChatForm button[type="submit"]').disabled=false;$('#multiMessages').replaceChildren();$('#multiChatList').replaceChildren();renderHistory();renderChat();renderMultiProjectAttachment();}});
      sharedMulti=createNativeMultiClient(sharedSync.nativeMulti,{transport:sharedSync,owner:currentUser.id});
      try{workspaceClient=createCanonicalWorkspaceClient(sharedSync,{owner:currentUser.id});await loadProjectsAndTasks();}catch{workspaceState='refresh_required';renderProjects();renderTasks();}
      activeChatId=null;await reloadSharedHistory();await loadLatestMultiChat();void initNormalGallery();return;
    }
    await loadProjectsAndTasks();await loadLatestMultiChat();
    
    const { data: chatRows, error: chatError } = await supabase
      .from("ai_chats")
      .select("id, title, model, updated_at")
      .eq("user_id", currentUser.id)
      .order("updated_at", { ascending: false });

    if (chatError) throw chatError;

    const chatIds = (chatRows || []).map(chat => chat.id);
    let messageRows = [];

    if (chatIds.length > 0) {
      const { data, error } = await supabase
        .from("ai_messages")
        .select("id, chat_id, role, content, created_at, attachments, research_job_id, citations")
        .in("chat_id", chatIds)
        .order("created_at", { ascending: true });

      if (error) throw error;

      messageRows = data || [];
    }

    chats = (chatRows || []).map(chat => ({
      ...chat,
      messages: messageRows
        .filter(message => message.chat_id === chat.id)
        .map(message => ({
          id:message.id,
          role: message.role,
          content: message.content,
          attachments: message.attachments,
          research_job_id:message.research_job_id,
          citations:message.citations,
          model: modelLabels[chat.model] || "Ранее сохранённый ответ"
        }))
    }));

    activeChatId = null;
    renderHistory();
    renderChat();

  } catch (error) {
    console.error("Ошибка загрузки чатов:", error);
    toast("Не удалось загрузить чаты. Проверь подключение к Supabase.");
  }
  }
  document.addEventListener("keydown",e=>{if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==="k"){e.preventDefault();newChat();}});
  renderProjects();
renderTasks();
initChats();
})();
