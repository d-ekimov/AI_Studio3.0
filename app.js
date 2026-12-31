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
  const pageNames = {chat:"Чат", compare:"Несколько ИИ", multi:"Мульти-ИИ", projects:"Проекты", tasks:"Задачи", models:"Модели"};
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
  let textRouting = null;
  // Closed build candidate: never enabled by URL, local storage or a web response.
  const NATIVE_MULTI_041_WEB_ENABLED=false;
  const NATIVE_MULTI_041_WEB_OWNERS=Object.freeze([]);
  let nativeMultiRequested=false;
  let nativeMultiPilot=null;
  const isLegacyTextModel=key=>['chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash'].includes(key);

  // Проекты и задачи загружаются из Supabase
  let tasks = [];
  let projects = [];
  // Disabled source gate and explicitly reviewed account allowlist; never URL/storage controlled.
  const WORKSPACE_ONLY_WEB_ENABLED=false;
  const WORKSPACE_ONLY_WEB_OWNERS=Object.freeze([]);
  let workspaceRequested=false,workspaceClient=null,workspaceTransport=null,workspaceView=null,workspaceState="loading",workspacePending=false,workspaceBusy=false,workspaceShowArchived=false,workspaceTaskFilter="all";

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
    if (!pageNames[page]) return;
    $$(".page").forEach(el=>el.classList.toggle("active-page",el.id===`page-${page}`));
    $$(".nav-item").forEach(el=>el.classList.toggle("active",el.dataset.page===page));
    $("#pageCrumb").textContent=pageNames[page];
    $("#sidebar").classList.remove("sidebar-open");
    window.scrollTo({top:0,behavior:"smooth"});
    if(workspaceRequested&&workspaceClient&&["projects","tasks"].includes(page)&&!workspaceBusy)void loadProjectsAndTasks();
  };
  $$("[data-page]").forEach(btn=>btn.addEventListener("click",()=>go(btn.dataset.page)));
  $("#menuToggle").addEventListener("click",()=>$("#sidebar").classList.toggle("sidebar-open"));
  document.addEventListener("click",e=>{if(window.innerWidth<=760 && $("#sidebar").classList.contains("sidebar-open") && !$("#sidebar").contains(e.target) && !$("#menuToggle").contains(e.target))$("#sidebar").classList.remove("sidebar-open");});
  const currentChat = () => chats.find(c=>c.id===activeChatId);
    const modelName = () => modelLabels[$("#modelSelect").value] || "Выбери модель";
    const renderHistory = () => {
    const list = $("#historyList");
    list.innerHTML = "";

    chats.slice(0, 12).forEach(c => {
      const row = document.createElement("div");
      row.className = "history-row";

      const openButton = document.createElement("button");
      openButton.type = "button";
      openButton.className =
        "history-item" + (c.id === activeChatId ? " selected" : "");
      openButton.innerHTML = "<span>◌</span><em></em>";
      $("em", openButton).textContent = c.title || "Новый чат";

      openButton.addEventListener("click", () => {
        if (chatSending) { toast("Дождись ответа."); return; }
        chatResearch.clear();
        activeChatId = c.id;
        if(c.model&&!isLegacyTextModel(c.model)) textRouting?.chooseSaved(c.model);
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

    if (!chats.length) {
      const p = document.createElement("div");
      p.style.cssText =
        "color:#686b7e;font-size:11px;padding:8px 10px";
      p.textContent = "Твои чаты появятся здесь";
      list.appendChild(p);
    }
  };
  const renderChat = () => {
    const c=currentChat(); const box=$("#messages");box.innerHTML="";
    $("#welcomeCard").style.display=c&&c.messages.length?"none":"flex";
    $("#suggestions").style.display=c&&c.messages.length?"none":"grid";
    if(c) c.messages.forEach(m=>{
      const row=document.createElement("div");row.className="message "+(m.role==="user"?"user":"assistant");
      const av=document.createElement("div");av.className="message-avatar";av.textContent=m.role==="user"?"D":"✳";
      const content=document.createElement("div");
content.className="message-content";
content.textContent=m.content ?? m.text ?? "";
      researchUI?.renderAnswer(m,content);
      if(m.role!=="user"){const small=document.createElement("small");small.textContent=m.model||modelName();content.appendChild(small);}
      attachmentsUI.renderSaved(m.attachments, content);
      row.append(av,content);box.appendChild(row);
    });
    box.scrollTop=box.scrollHeight;
    const pending = c?.messages.findLast(m=>m.role==="user");
    if(pending?.research_job_id&&!c.messages.some(m=>m.role==="assistant"&&m.research_job_id===pending.research_job_id))chatResearch.offerResume(pending.research_job_id,(_,newAnswer)=>resumeChatResearch(c,pending,newAnswer));
  };
  const persistChats=()=>{renderHistory();};
const newChat=()=>{if(chatSending){toast("Дождись ответа.");return;}chatResearch.clear();activeChatId=null;renderChat();renderHistory();go("chat");$("#messageInput").focus();};
  $("#newChat").addEventListener("click",newChat);
  function updateModelVisual(notify=false) {
    const val=$("#modelSelect").value,family=textRouting?.family(val)||({chatgpt:"openai",deepseek:"deepseek",gemini:"gemini"})[val];
    $("#activeModelName").textContent=modelName();
    const icon=$(".model-select-wrap .provider-icon",$("#page-chat"));
    icon.classList.remove("openai","deepseek","gemini","grok");
    icon.classList.add(family==="deepseek"?"deepseek":"openai");
    if(family==="deepseek")icon.innerHTML='<img src="./images/logos/deepseek.jpeg" alt="DeepSeek">';
    else if(family==="gemini")icon.innerHTML='<img src="./images/logos/gemini.png" alt="Gemini">';
    else if(family==="openai")icon.innerHTML='<img src="./images/logos/gpt.jpeg" alt="GPT">';
    else icon.textContent=family==="grok"?"✧":"";
    const plain=!!val&&!isLegacyTextModel(val),notice=$("#chatModelCompatibility");
    if(notice){notice.hidden=!plain;notice.textContent=plain?"Только текст: файлы и интернет-поиск недоступны для этой модели. Для них выбери совместимую модель.":"";}
    if(!chatSending){
      const attach=$("#attachButton"),research=$("#chatResearchMode");
      if(attach)attach.disabled=plain;
      // Do not silently discard an existing research choice. Let the user
      // turn it off, while all unsupported sends remain blocked.
      if(research)research.disabled=plain&&chatResearch.mode()==="off";
    }
    if(notify&&val)toast("Выбрана модель: "+modelName());
  }
  $("#modelSelect").addEventListener("change",()=>updateModelVisual(true));
  $("#chatResearchMode")?.addEventListener("change",()=>updateModelVisual(false));
  async function authorizeNewTextRoute(selected,{research=false,attachments=false}={}){
    if(isLegacyTextModel(selected))return null;
    if(!textRouting)throw Error("Каталог не подтверждён. Обнови каталог в разделе «Модели».");
    return await textRouting.authorize(selected,{research,attachments});
  }
  async function finishChatAnswer(c,selected,researchId,answerRequestId){
    const bounded=window.AIStudioGenAPI.context(c.messages);
    const route=await authorizeNewTextRoute(selected,{research:!!researchId,attachments:bounded.some(m=>m.attachments?.length)});
    const reply=await genapi.chat(selected,c.messages,{researchId,answerRequestId,...(route?{expectedModelId:route.id,expectedOwner:route.owner}:{})});
    const saved={id:crypto.randomUUID(),role:"assistant",content:reply.content,...(researchId?{research_job_id:researchId,citations:reply.citations||[]}:{} )};
    c.messages.push({...saved,model:modelLabels[selected]});if(activeChatId===c.id)renderChat();
    const {error:messageError}=await supabase.from("ai_messages").insert({chat_id:c.id,...saved});
    if(messageError)throw new Error("Ответ получен, но история не сохранена. Скопируй ответ; повторная отправка создаст новый платный запрос.");
    c.model=selected;const {error}=await supabase.from("ai_chats").update({updated_at:new Date().toISOString(),model:selected}).eq("id",c.id).eq("user_id",currentUser.id);
    if(error)toast("Сообщения сохранены, но дата чата не обновлена.");persistChats();
  }
  async function resumeChatResearch(c,message,newAnswer=false){
    if(chatSending)return;if(!isLegacyTextModel(c.model||$("#modelSelect").value)){toast("Эта модель не поддерживает интернет-поиск. Выбери совместимую модель.");return;}chatSending=true;chatResearch.lock(true);chatFiles.lock(true);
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
    const selected = $("#modelSelect").value;
    if(!selected){toast("Выбери текстовую модель.");return;}
    if(!isLegacyTextModel(selected)&&(requestedFiles||chatResearch.mode()!=="off")){toast("Эта модель пока поддерживает только текст без файлов и поиска.");return;}
    const button = $("#chatForm button[type='submit']");
    const input = $("#messageInput");
    chatSending = true; button.disabled = true; input.disabled = true;
    chatFiles.lock(true);
    chatResearch.lock(true);
    try {
      const existingContext=window.AIStudioGenAPI.context([...(currentChat()?.messages||[]),{role:"user",content:text}]);
      await authorizeNewTextRoute(selected,{research:chatResearch.mode()!=="off",attachments:requestedFiles||existingContext.some(m=>m.attachments?.length)});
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
    finally { chatSending = false; chatFiles.lock(false); chatResearch.lock(false); button.disabled = false; input.disabled = false; input.focus();updateModelVisual(false);renderChat(); }
  };
  $("#chatForm").addEventListener("submit",e=>{e.preventDefault();sendMessage($("#messageInput").value);});
  $("#messageInput").addEventListener("keydown",e=>{if(e.key==="Enter"&&!e.shiftKey){e.preventDefault();sendMessage(e.target.value);}});
  $$(".suggestion").forEach(b=>b.addEventListener("click",()=>sendMessage(b.dataset.prompt)));
  $("#clearHistory").addEventListener("click", () => {
  const clear = async () => {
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
  function resetComparison() {
    compareResearch.clear();
    comparison = null;
    for (const slot of [1, 2]) {
      $("#compareAnswer" + slot).textContent = "Ответ появится после отправки запроса.";
      $("#compareState" + slot).textContent = "Готов к запуску";
      $("#compareCopy" + slot).disabled = true;
      $("#compareRetry" + slot).hidden = true;
    }
    $("#compareStatus").textContent = "Два независимых ответа на один запрос. Каждый запуск оплачивается отдельно.";
  }
  async function compareSlot(slot, round) {
    const model = round.models[slot - 1];
    const state = $("#compareState" + slot);
    const answer = $("#compareAnswer" + slot);
    const started = Date.now();
    state.textContent = modelLabels[model] + " · Получаем ответ…";
    answer.classList.remove("muted-answer"); answer.textContent = "Ожидаем ответ GenAPI…";
    round.results[slot] = { status: "running" };
    try {
      const result = await genapi.chat(model, [{ role: "user", content: round.prompt, ...(round.attachments?.length ? { attachments: round.attachments } : {}) }],{researchId:round.researchId,answerRequestId:round.answerIds?.[slot]||round.messageId});
      round.results[slot] = { status: "success", content: result.content };
      answer.textContent = result.content;
      researchUI?.renderAnswer(result,answer);
      state.textContent = modelLabels[model] + " · Готово за " + Math.ceil((Date.now() - started) / 1000) + " с";
      if (round.chatId) {
        try {
          const { error } = await supabase.from("multi_ai_messages").insert({ chat_id: round.chatId, role: "assistant", model_key: model, speaker: modelLabels[model], content: result.content,...(round.researchId?{research_job_id:round.researchId,citations:result.citations||[]}:{} ) });
          if (error) throw error;
        } catch { round.results[slot].unsaved = true; state.textContent += " · Ответ не сохранён, скопируй его"; }
      }
    } catch (error) {
      round.results[slot] = { status: "error" };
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
      if(comparison.researchId){comparison.answerIds||={};comparison.answerIds[slot]=crypto.randomUUID();}
      await executeComparison(comparison, [slot]);
    });
    updateCompareModel(slot);
  }
  $("#compareRun").addEventListener("click", async () => {
    if (compareBusy) return;
    if (!currentUser) { toast("Сначала войди в аккаунт."); return; }
    try {
      const prompt = workflows.validatePrompt($("#comparePrompt").value.trim() || (compareFiles.count() ? "Проанализируй прикреплённые файлы." : ""));
      if(compareResearch.mode()!=="off"&&prompt.length>500)throw new Error("Для интернет-поиска сократи запрос до 500 символов.");
      const models = [$("#compareModel1").value, $("#compareModel2").value];
      if (models[0] === models[1]) { toast("Выбери две разные модели для сравнения."); return; }
      comparison = { prompt, models, results: {}, attachments: [],messageId:crypto.randomUUID() };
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
    if(nativeMultiRequested)throw Error('Старый маршрут Мульти-ИИ отключён в закрытой проверке.');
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
    if(nativeMultiRequested)throw Error('Старый маршрут Мульти-ИИ отключён в закрытой проверке.');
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
    if(nativeMultiRequested)throw Error('Старый маршрут Мульти-ИИ отключён в закрытой проверке.');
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
    if(nativeMultiRequested)return;
    if (!currentUser) return;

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
    if(nativeMultiRequested)return;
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
    if(nativeMultiRequested)return;
    if (!currentUser) return;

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
    if(nativeMultiRequested)return;
    if (multiSending || multiOpening) { toast("Дождись завершения текущего действия."); return; }
    if (!currentUser) {
      toast("Сначала войди в аккаунт.");
      return;
    }

    const confirmed = confirm(
      "Удалить ВСЕ диалоги Мульти-ИИ?\n\nВся история этих диалогов будет удалена. Это действие нельзя отменить."
    );

    if (!confirmed) return;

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
    if(nativeMultiRequested)return;
    if (multiSending || multiOpening) { toast("Дождись завершения текущего действия."); return; }
    multiResearch.clear();
    currentMultiChatId = null;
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

  // Generate one reply per participant; a provider failure never discards other replies.
  async function runMultiDiscussion(chatId, models, sequential, prompt, researchId = null, answerRequestId = null) {
    if(nativeMultiRequested)throw Error('Старый маршрут Мульти-ИИ отключён в закрытой проверке.');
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
    if(nativeMultiRequested){event.preventDefault();return;}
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

    const sendButton = $("#multiChatForm button[type='submit']");
    const sequential = $("#multiAutoMode").checked;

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
      function workspaceEditable(){return workspaceRequested&&workspaceClient&&workspaceState==="ready"&&!workspacePending&&!workspaceBusy&&workspaceView!=null;}
  function workspaceResult(view){
    workspaceView=view;
    projects=view?view.payload.projects.map(p=>({...p,desc:p.description})):[];
    tasks=view?view.payload.tasks.map(t=>({...t,project_id:t.projectId,desc:t.description})):[];
    if(workspaceTaskFilter!=="all"&&workspaceTaskFilter!=="personal"&&!projects.some(p=>p.id===workspaceTaskFilter))workspaceTaskFilter="all";
    renderProjects();renderTasks();
  }
  function workspaceStatus(){
    if(!workspaceRequested)return;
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
    workspaceBusy=true;renderProjects();renderTasks();
    try{
      const r=await c.mutate(expected,op);if(workspaceClient!==c||currentUser?.id!==owner)return false;
      workspacePending=r.pending===true;
      if(["saved","replayed"].includes(r.state)){workspaceState="ready";workspaceResult(r.view);toast(success);return true;}
      workspaceState=r.state==="conflict"?"refresh_required":workspacePending?"ready":"refresh_required";workspaceResult(r.view);
      toast(r.state==="receipt_unconfirmed"?"Операция не подтверждена. Не отправляй её заново.":r.state==="conflict"?"Данные изменились на другом устройстве. Обнови и проверь черновик.":"Изменение не сохранено. Проверь данные.");return false;
    }catch{if(workspaceClient===c&&currentUser?.id===owner){workspaceState="refresh_required";try{workspacePending=c.hasPending();}catch{}toast("Сервер не подтвердил действие. Сначала обнови данные.");}return false;}
    finally{if(workspaceClient===c&&currentUser?.id===owner){workspaceBusy=false;renderProjects();renderTasks();}}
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
    if(workspaceRequested){
      const c=workspaceClient,owner=currentUser.id;if(!c||workspaceBusy){workspaceStatus();return;}
      workspaceBusy=true;workspaceState=workspaceView?"refresh_required":"loading";renderProjects();renderTasks();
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

    projects.filter(p=>!workspaceRequested||p.archived===workspaceShowArchived).forEach(p => {
      const card = document.createElement("article");
      card.className = "project-card";

      const taskCount = tasks.filter(t => t.project_id === p.id).length;

      const icon=document.createElement("div");icon.className="project-icon "+(["purple-bg","blue-bg","green-bg","pink-bg","orange-bg","cyan-bg"].includes(p.color)?p.color:"purple-bg");icon.textContent=p.icon||"✧";
      const badge=document.createElement("span");badge.className="project-state"+(p.state==="Идея"?" quiet-state":"");badge.textContent=p.archived?"В архиве":p.state||"В работе";
      const title=document.createElement("h3");title.textContent=p.name;
      const desc=document.createElement("p");desc.textContent=p.desc||"";
      const meta=document.createElement("div");meta.className="project-meta";
      for(const value of [workspaceRequested?"◷ Облако":"◷ Supabase",taskCount+" задач"]){const span=document.createElement("span");span.textContent=value;meta.append(span);}
      const open=document.createElement("button");open.type="button";open.className="text-action";open.textContent="Открыть проект →";
      open.addEventListener("click",()=>workspaceRequested&&workspaceEditable()?workspaceProjectDialog(p):openDialog(p.name,[p.desc||"Описание проекта не указано.",p.notes?"Заметки: "+p.notes:"",p.instructions?"Инструкции для ИИ: "+p.instructions:""].filter(Boolean).join("\n\n"),"Понятно",()=>{}));
      card.append(icon,badge,title,desc,meta,open);
      if(workspaceRequested){
        const actions=document.createElement("div");actions.className="workflow-actions";
        const add=(name,action,disabled=false)=>{const b=document.createElement("button");b.type="button";b.className="outline-btn";b.textContent=name;b.disabled=disabled;b.addEventListener("click",action);actions.append(b);};
        add("Задачи проекта",()=>{workspaceTaskFilter=p.id;go("tasks");renderTasks();});
        add("Добавить задачу",()=>workspaceTaskDialog(null,p.id),!workspaceEditable());
        add(p.archived?"Вернуть из архива":"Архивировать",()=>workspaceChange(workspaceView.revision,{action:"project_patch",id:p.id,patch:{archived:!p.archived}}),!workspaceEditable());
        add("Удалить",()=>{if(confirm("Удалить проект? Связанные задачи останутся в личном списке."))void workspaceChange(workspaceView.revision,{action:"project_delete",id:p.id,confirmed:true},"Проект удалён.");},!workspaceEditable());
        const order=projects.map(x=>x.id),at=order.indexOf(p.id);
        for(const [label,step] of [["↑",-1],["↓",1]])add(label,()=>{const ids=[...order];[ids[at],ids[at+step]]=[ids[at+step],ids[at]];void workspaceChange(workspaceView.revision,{action:"project_reorder",ids});},!workspaceEditable()||at+step<0||at+step>=order.length);
        card.append(actions);
      }

      grid.appendChild(card);
    });

    const add = document.createElement("button");
    add.className = "add-project-card";
    add.innerHTML = "<span>＋</span><strong>Создать проект</strong><small>Начни с чистого листа</small>";
    add.addEventListener("click", createProject);if(workspaceRequested)add.disabled=!workspaceEditable();
    grid.appendChild(add);workspaceStatus();
  };

  // Создание проекта в Supabase
  function createProject() {
    if(workspaceRequested){workspaceProjectDialog();return;}
    openDialog(
      "Новый проект",
      "Дай проекту название и коротко опиши цель.",
      "Создать",
      async () => {
        if (!currentUser) {
          toast("Войди в аккаунт.");
          return false;
        }

        if(workspaceRequested){toast("Открой форму общего хранилища заново.");return false;}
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
    if(workspaceRequested){let select=$("#workspaceProjectTaskFilter");if(!select){select=document.createElement("select");select.id="workspaceProjectTaskFilter";select.setAttribute("aria-label","Проект задачи");$("#taskFilter").after(select);select.addEventListener("change",()=>{workspaceTaskFilter=select.value;renderTasks();});}select.replaceChildren();for(const [v,label] of [["all","Все проекты"],["personal","Личные задачи"],...projects.map(p=>[p.id,p.name])]){const opt=document.createElement("option");opt.value=v;opt.textContent=label;select.append(opt);}select.value=workspaceTaskFilter;}

    tasks
      .filter(t=>!workspaceRequested||workspaceTaskFilter==="all"||(workspaceTaskFilter==="personal"?t.project_id===null:t.project_id===workspaceTaskFilter))
      .filter(t =>
        filter === "all" ||
        (filter === "done" ? t.done : !t.done)
      )
      .forEach(t => {
        const row = document.createElement("div");
        row.className = "task-row" + (t.done ? " completed" : "") + (workspaceRequested?" workspace-task-row":"");

        const check = document.createElement("input");
        check.type = "checkbox";
        check.className = "task-check";
        check.checked = t.done;
        check.setAttribute("aria-label", "Отметить задачу выполненной");if(workspaceRequested)check.disabled=!workspaceEditable();

        check.addEventListener("change", async () => {
          if (!currentUser) return;

          if(workspaceRequested){const done=check.checked;check.checked=t.done;await workspaceChange(workspaceView?.revision,{action:"task_patch",id:t.id,patch:{done}});return;}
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
        if(workspaceRequested){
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
    if(workspaceRequested){workspaceTaskDialog(null,workspaceTaskFilter!=="all"&&workspaceTaskFilter!=="personal"?workspaceTaskFilter:null);return;}
    openDialog(
      "Новая задача",
      "Добавь небольшой следующий шаг.",
      "Добавить",
      async () => {
        if (!currentUser) {
          toast("Войди в аккаунт.");
          return false;
        }

        if(workspaceRequested){toast("Открой форму общего хранилища заново.");return false;}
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
    const d=$("#appDialog");$("#dialogTitle").textContent=title;$("#dialogText").textContent=text;$("#dialogConfirm").textContent=confirmLabel;const box=$("#dialogFields");box.innerHTML="";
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
    nativeMultiRequested=NATIVE_MULTI_041_WEB_ENABLED===true&&NATIVE_MULTI_041_WEB_OWNERS.includes(currentUser.id);
    workspaceRequested=WORKSPACE_ONLY_WEB_ENABLED===true&&WORKSPACE_ONLY_WEB_OWNERS.includes(currentUser.id);
    if(workspaceRequested){renderProjects();renderTasks();}
    renderSidebarProfile(currentUser);
    try {
      const {mountWebTextModelRouting}=await import("./web-text-model-routing.mjs?v=20261230");
      textRouting=mountWebTextModelRouting(supabase,{getOwner:()=>currentUser?.id,labels:modelLabels,onSelection:()=>updateModelVisual(false)});
      await textRouting.load();
    } catch {
      document.querySelectorAll(".text-family-status").forEach(el=>{el.textContent="Каталог не подтверждён";});
    }
    if(workspaceRequested){
      const owner=currentUser.id;
      const invalidate=()=>{workspaceClient=null;workspaceTransport=null;workspaceView=null;workspaceState="refresh_required";workspacePending=false;workspaceBusy=false;projects=[];tasks=[];if($("#appDialog").open)$("#appDialog").close();renderProjects();renderTasks();};
      try{
        const {createWorkspaceOnlyTransport}=await import("./workspace-only-web-transport.mjs");
        const {createCanonicalWorkspaceClient}=await import("./shared-workspace-client.mjs");
        workspaceTransport=await createWorkspaceOnlyTransport(supabase,{enabled:true,owner,baseUrl:SUPABASE_URL,publishableKey:SUPABASE_KEY,onInvalidate:invalidate});
        workspaceClient=createCanonicalWorkspaceClient(workspaceTransport,{owner});
      }catch{invalidate();}
    }
    await loadProjectsAndTasks();
    
    if(nativeMultiRequested){
      try{const {mountNativeMulti041Pilot}=await import("./native-multi-041-web-ui.mjs?v=20261230");nativeMultiPilot=mountNativeMulti041Pilot($("#page-multi"),supabase,{enabled:true,getOwner:()=>currentUser?.id});}
      catch{const page=$("#page-multi");for(const child of [...page.children]){child.hidden=true;child.style.display='none';}const notice=document.createElement("p");notice.textContent="Закрытый серверный Мульти-ИИ недоступен. Старый маршрут не запускается вместо него.";page.append(notice);}
    }else await loadLatestMultiChat();
    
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
