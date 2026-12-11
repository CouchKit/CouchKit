<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { withBase } from 'vitepress'

export type CompanionPadConfig =
  | { kind: 'layout'; spec: Record<string, unknown> }
  | { kind: 'html'; html: string }

export interface PhoneStorageSnapshot {
  local: Record<string, string>
  session: Record<string, string>
}

const props = defineProps<{
  padConfig: CompanionPadConfig | null
  orientation: 'portrait' | 'landscape'
  screenW: number
  screenH: number
  scale: number
  gameTitle: string
  sessionStorageState: PhoneStorageSnapshot
}>()

const emit = defineEmits<{
  (e: 'ws-open', connId: string): void
  (e: 'ws-send', payload: { connId: string; raw: string }): void
  (e: 'ws-close', connId: string): void
  (e: 'storage-sync', payload: { op: 'set' | 'remove' | 'clear'; area: 'local' | 'session'; key?: string; value?: string }): void
  (e: 'meta', payload: { phase: string | null; orientationMode: 'auto' | 'portrait' | 'landscape'; orientation: string | null }): void
  (e: 'seat-status', payload: { status: 'connecting' | 'seated' | 'full' | 'offline'; seat: number }): void
  (e: 'close-modal'): void
  (e: 'phone-tab', shiftKey: boolean): void
  (e: 'phone-key', payload: { eventType: 'keydown' | 'keyup'; key: string; code: string; shiftKey: boolean }): void
  (e: 'phone-interaction'): void
}>()

const iframeRef = ref<HTMLIFrameElement | null>(null)
const mountKey = ref(0)
const activeNonce = ref('')
const hapticPulse = ref(false)
const seatStatus = ref<'connecting' | 'seated' | 'full' | 'offline'>('connecting')
const seatNumber = ref(0)
const hostError = ref<string | null>(null)

let port1: MessagePort | null = null
let hapticTimer: ReturnType<typeof setTimeout> | null = null
let lastKind: 'layout' | 'html' | null = null
let lastHtml = ''
let lastLayoutJson = ''
let portReady = false
const activeConnIds = new Set<string>()

const logicalW = computed(() => (props.orientation === 'landscape' ? 844 : 390))
const logicalH = computed(() => (props.orientation === 'landscape' ? 390 : 844))

function nextNonce(): string {
  return 'ckp' + Math.random().toString(36).slice(2, 10) + Date.now().toString(36)
}

function safeEmbedJson(val: unknown): string {
  return JSON.stringify(val)
    .replace(/</g, '\\u003c')
    .replace(/>/g, '\\u003e')
    .replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029')
}

function buildSrcdocPreScript(nonce: string, storage: PhoneStorageSnapshot): string {
  const safeNonce = safeEmbedJson(nonce)
  const safeStorage = safeEmbedJson({
    local: storage?.local || {},
    session: storage?.session || {},
  })
  const closeTag = '</' + 'script>'
  return `<script>(function(){'use strict';
var NONCE=${safeNonce},INIT_STORE=${safeStorage};
var port=null,qMsgs=[],qOpens=[],socks=Object.create(null),wsSeq=1;
function postPort(m){if(port){try{port.postMessage(m);}catch(e){}}else{qMsgs.push(m);}}
function makeMem(area,seed){var s=Object.create(null);if(seed&&typeof seed==='object'){var sk=Object.keys(seed);for(var i=0;i<sk.length;i++)s[sk[i]]=String(seed[sk[i]]);}return{getItem:function(k){var p=String(k);return Object.prototype.hasOwnProperty.call(s,p)?s[p]:null},setItem:function(k,v){var p=String(k),val=String(v);s[p]=val;postPort({type:'ck-storage-set',area:area,key:p,value:val});},removeItem:function(k){var p=String(k);delete s[p];postPort({type:'ck-storage-remove',area:area,key:p});},clear:function(){s=Object.create(null);postPort({type:'ck-storage-clear',area:area});},key:function(i){var ks=Object.keys(s);return i>=0&&i<ks.length?ks[i]:null},get length(){return Object.keys(s).length}};}
var mL=makeMem('local',INIT_STORE.local),mS=makeMem('session',INIT_STORE.session);
try{Object.defineProperty(window,'localStorage',{value:mL,configurable:true});}catch(e){}
try{Object.defineProperty(window,'sessionStorage',{value:mS,configurable:true});}catch(e){}
try{window.BroadcastChannel=function(){this.onmessage=null;this.postMessage=function(){};this.close=function(){};this.addEventListener=function(){};this.removeEventListener=function(){};};}catch(e){}
try{Object.defineProperty(navigator,'vibrate',{value:function(p){postPort({type:'ck-haptic',pattern:p});return true;},configurable:true});}catch(e){}
var NativeWS=window.WebSocket,WS_RE=/\\/ws(?:[?#]|$)/i;
function ShimWS(url,protos){
  var raw=String(url||'');
  if(!WS_RE.test(raw)){return protos!==undefined?new NativeWS(url,protos):new NativeWS(url);}
  var self=this,id='ws-'+(wsSeq++);
  this._id=id;this.url=raw;this.protocol='';this.extensions='';this.bufferedAmount=0;this.binaryType='blob';
  this.readyState=0;this.onopen=null;this.onmessage=null;this.onclose=null;this.onerror=null;
  this._ls={open:[],message:[],close:[],error:[]};
  socks[id]=this;
  function doOpen(){if(self.readyState!==0)return;self.readyState=1;postPort({type:'ck-ws-open',id:id});self._emit('open',new Event('open'));}
  if(port){setTimeout(doOpen,0);}else{qOpens.push(doOpen);}
}
ShimWS.CONNECTING=0;ShimWS.OPEN=1;ShimWS.CLOSING=2;ShimWS.CLOSED=3;
ShimWS.prototype.CONNECTING=0;ShimWS.prototype.OPEN=1;ShimWS.prototype.CLOSING=2;ShimWS.prototype.CLOSED=3;
ShimWS.prototype.addEventListener=function(t,fn){if(typeof fn!=='function'||!this._ls[t])return;if(this._ls[t].indexOf(fn)<0)this._ls[t].push(fn);};
ShimWS.prototype.removeEventListener=function(t,fn){var a=this._ls[t];if(!a)return;var i=a.indexOf(fn);if(i>=0)a.splice(i,1);};
ShimWS.prototype.dispatchEvent=function(ev){if(!ev||!ev.type)return true;this._emit(ev.type,ev);return true;};
ShimWS.prototype._emit=function(t,ev){
  var p=this['on'+t];if(typeof p==='function'){try{p.call(this,ev);}catch(e){console.error(e);}}
  var a=(this._ls[t]||[]).slice();for(var i=0;i<a.length;i++){try{a[i].call(this,ev);}catch(e){console.error(e);}}
};
ShimWS.prototype.send=function(d){if(this.readyState!==1)return;postPort({type:'ck-ws-send',id:this._id,data:String(d)});};
ShimWS.prototype.close=function(code,reason){
  if(this.readyState>=2)return;this.readyState=3;delete socks[this._id];
  postPort({type:'ck-ws-close',id:this._id});
  var ev;try{ev=new CloseEvent('close',{code:code||1000,reason:reason||'',wasClean:true});}catch(e){ev=new Event('close');}
  this._emit('close',ev);
};
window.WebSocket=ShimWS;
function getFocusables(){
  var sel='button:not([disabled]),[href],input:not([disabled]):not([type="hidden"]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"])';
  return Array.prototype.slice.call(document.querySelectorAll(sel)).filter(function(el){
    var st=window.getComputedStyle(el);if(st.display==='none'||st.visibility==='hidden')return false;
    var r=el.getBoundingClientRect();return r.width>0&&r.height>0;
  });
}
function focusEdge(fromEnd){
  var ls=getFocusables();
  if(ls.length){try{(fromEnd?ls[ls.length-1]:ls[0]).focus();}catch(e){}return;}
  if(document.body){document.body.tabIndex=-1;try{document.body.focus();}catch(e){}}
}
var ROLES={slider:1,spinbutton:1,listbox:1,radiogroup:1,menu:1,menubar:1,grid:1,tablist:1};
function isEditable(el){if(!el||!el.tagName)return false;var t=el.tagName.toUpperCase();return t==='INPUT'||t==='TEXTAREA'||t==='SELECT'||!!el.isContentEditable;}
function isWidgetRole(el){if(!el||typeof el.getAttribute!=='function')return false;return !!ROLES[String(el.getAttribute('role')||'').toLowerCase()];}
function isActionEl(el){if(!el||!el.tagName)return false;var t=el.tagName.toUpperCase();return t==='BUTTON'||t==='A';}
function isGameKey(e){if(e.metaKey||e.ctrlKey||e.altKey)return false;if(e.key==='Enter'||e.key===' '||e.key==='Backspace')return true;if(e.key&&e.key.indexOf('Arrow')===0)return true;return typeof e.key==='string'&&e.key.length===1;}
function fwdKey(type,e){if(!isGameKey(e))return;var act=document.activeElement;if(isEditable(act)||isWidgetRole(act))return;if(isActionEl(act)&&(e.key==='Enter'||e.key===' '))return;if(type==='keydown')e.preventDefault();postPort({type:'ck-key',eventType:type,key:e.key,code:e.code,shiftKey:!!e.shiftKey});}
window.addEventListener('keydown',function(e){
  if(e.key==='Escape'&&e.shiftKey){e.preventDefault();e.stopImmediatePropagation();postPort({type:'ck-close-modal'});return;}
  if(e.key==='Tab'){
    var ls=getFocusables();
    if(!ls.length){e.preventDefault();postPort({type:'ck-phone-tab',shiftKey:!!e.shiftKey});return;}
    var act=document.activeElement;
    if(!e.shiftKey&&act===ls[ls.length-1]){e.preventDefault();postPort({type:'ck-phone-tab',shiftKey:false});}
    else if(e.shiftKey&&(act===ls[0]||ls.indexOf(act)<0)){e.preventDefault();postPort({type:'ck-phone-tab',shiftKey:true});}
    return;
  }
  fwdKey('keydown',e);
},true);
window.addEventListener('keyup',function(e){fwdKey('keyup',e);},true);
var lastAct=0;
function noteAct(){var now=Date.now();if(now-lastAct<250)return;lastAct=now;postPort({type:'ck-phone-interaction'});}
window.addEventListener('pointerdown',noteAct,true);
window.addEventListener('keydown',noteAct,true);
window.addEventListener('message',function(ev){
  if(ev.source!==window.parent)return;
  var d=ev.data;if(!d||typeof d!=='object'||d.type!=='ck-pad-port'||d.nonce!==NONCE)return;
  if(!ev.ports||!ev.ports[0])return;
  port=ev.ports[0];
  port.onmessage=function(me){
    var m=me.data;if(!m||typeof m!=='object')return;
    if(m.type==='ck-ws-message'){var s=socks[m.id];if(s&&s.readyState===1)s._emit('message',new MessageEvent('message',{data:m.data}));}
    else if(m.type==='ck-ws-closed'){var s2=socks[m.id];if(s2&&s2.readyState<3){s2.readyState=3;delete socks[m.id];s2._emit('close',new Event('close'));}}
    else if(m.type==='ck-focus-phone'){focusEdge(!!m.fromEnd);}
  };
  if(typeof port.start==='function')port.start();
  var qs=qMsgs.splice(0,qMsgs.length);for(var i=0;i<qs.length;i++){try{port.postMessage(qs[i]);}catch(e){}}
  var qo=qOpens.splice(0,qOpens.length);for(var j=0;j<qo.length;j++){try{qo[j]();}catch(e){}}
});
window.parent.postMessage({type:'ck-pad-ready',nonce:NONCE},'*');
})();${closeTag}`
}

function wrapPadHtml(rawHtml: string, nonce: string, storage: PhoneStorageSnapshot): string {
  const pre = buildSrcdocPreScript(nonce, storage)
  // Match the first real <head> tag outside HTML comments.
  const tokenRe = /<!--[\s\S]*?-->|<head\b[^>]*>/gi
  let m: RegExpExecArray | null
  while ((m = tokenRe.exec(rawHtml)) !== null) {
    if (!m[0].startsWith('<!--')) {
      const insertAt = m.index + m[0].length
      return rawHtml.slice(0, insertAt) + pre + rawHtml.slice(insertAt)
    }
  }
  return pre + rawHtml
}

const padHostUrl = computed(() =>
  props.padConfig?.kind === 'layout' && activeNonce.value
    ? withBase(`/play/pad-host.html?nonce=${encodeURIComponent(activeNonce.value)}`)
    : ''
)

// Capture storage snapshot at mount/remount time so writing back to sessionStorageState does not re-trigger srcdoc reload.
const wrappedSrcdoc = ref('')

function triggerHapticPulse(): void {
  hapticPulse.value = false
  if (hapticTimer) clearTimeout(hapticTimer)
  requestAnimationFrame(() => {
    hapticPulse.value = true
    hapticTimer = setTimeout(() => {
      hapticPulse.value = false
      hapticTimer = null
    }, 170)
  })
}

function updateSeatStatus(status: 'connecting' | 'seated' | 'full' | 'offline', seat = seatNumber.value): void {
  seatStatus.value = status
  seatNumber.value = seat
  emit('seat-status', { status, seat })
}

function teardownPort(notifyCloses: boolean): void {
  if (notifyCloses && activeConnIds.size > 0) {
    for (const connId of activeConnIds) {
      emit('ws-send', { connId, raw: JSON.stringify({ t: 'bye' }) })
      emit('ws-close', connId)
    }
  }
  activeConnIds.clear()
  portReady = false
  if (port1) {
    port1.onmessage = null
    try { port1.close() } catch (_) {}
    port1 = null
  }
}

function postLayoutSpecIfReady(): void {
  if (!port1 || !portReady || props.padConfig?.kind !== 'layout') return
  try {
    port1.postMessage({
      type: 'ck-mount',
      spec: JSON.parse(JSON.stringify(props.padConfig.spec)),
      storage: {
        local: Object.assign({}, props.sessionStorageState.local),
        session: Object.assign({}, props.sessionStorageState.session),
      },
    })
  } catch (_) {}
}

function onPortMessage(ev: MessageEvent): void {
  const d = ev.data
  if (!d || typeof d !== 'object') return

  if (d.type === 'ck-ws-open' && typeof d.id === 'string') {
    activeConnIds.add(d.id)
    emit('ws-open', d.id)
  } else if (d.type === 'ck-ws-send' && typeof d.id === 'string' && typeof d.data === 'string') {
    emit('ws-send', { connId: d.id, raw: d.data })
  } else if (d.type === 'ck-ws-close' && typeof d.id === 'string') {
    activeConnIds.delete(d.id)
    emit('ws-close', d.id)
  } else if (
    d.type === 'ck-storage-set' &&
    (d.area === 'local' || d.area === 'session') &&
    typeof d.key === 'string' &&
    typeof d.value === 'string'
  ) {
    emit('storage-sync', { op: 'set', area: d.area, key: d.key, value: d.value })
  } else if (
    d.type === 'ck-storage-remove' &&
    (d.area === 'local' || d.area === 'session') &&
    typeof d.key === 'string'
  ) {
    emit('storage-sync', { op: 'remove', area: d.area, key: d.key })
  } else if (d.type === 'ck-storage-clear' && (d.area === 'local' || d.area === 'session')) {
    emit('storage-sync', { op: 'clear', area: d.area })
  } else if (d.type === 'ck-haptic') {
    triggerHapticPulse()
  } else if (d.type === 'ck-meta') {
    const mode = d.orientationMode === 'landscape' || d.orientationMode === 'portrait' ? d.orientationMode : 'auto'
    emit('meta', {
      phase: typeof d.phase === 'string' ? d.phase : null,
      orientationMode: mode,
      orientation: typeof d.orientation === 'string' ? d.orientation : null,
    })
  } else if (d.type === 'ck-seat' && typeof d.seat === 'number') {
    updateSeatStatus('seated', d.seat)
  } else if (d.type === 'ck-state' && typeof d.status === 'string') {
    if (d.status === 'seated') updateSeatStatus('seated', seatNumber.value || 1)
    else if (d.status === 'full') updateSeatStatus('full', 0)
    else if (d.status === 'connecting' || d.status === 'reconnecting') updateSeatStatus('connecting', 0)
  } else if (d.type === 'ck-error' && typeof d.message === 'string') {
    hostError.value = d.message
  } else if (d.type === 'ck-close-modal') {
    emit('close-modal')
  } else if (d.type === 'ck-phone-tab') {
    emit('phone-tab', !!d.shiftKey)
  } else if (
    d.type === 'ck-key' &&
    (d.eventType === 'keydown' || d.eventType === 'keyup') &&
    typeof d.key === 'string'
  ) {
    emit('phone-key', {
      eventType: d.eventType,
      key: d.key,
      code: typeof d.code === 'string' ? d.code : '',
      shiftKey: !!d.shiftKey,
    })
  } else if (d.type === 'ck-phone-interaction') {
    emit('phone-interaction')
  }
}

function onWindowMessage(ev: MessageEvent): void {
  const frame = iframeRef.value
  // Validate strictly via ev.source === iframe.contentWindow (never ev.origin, since srcdoc origin is 'null').
  if (!frame || !frame.contentWindow || ev.source !== frame.contentWindow) return
  const d = ev.data
  if (!d || typeof d !== 'object' || d.type !== 'ck-pad-ready') return
  if (activeNonce.value && d.nonce !== activeNonce.value) return

  teardownPort(true)
  const channel = new MessageChannel()
  port1 = channel.port1
  port1.onmessage = onPortMessage
  if (typeof port1.start === 'function') port1.start()
  portReady = true

  try {
    frame.contentWindow.postMessage(
      { type: 'ck-pad-port', nonce: activeNonce.value },
      '*',
      [channel.port2]
    )
  } catch (_) {}

  if (props.padConfig?.kind === 'layout') {
    postLayoutSpecIfReady()
  }
}

function deliverTvFrame(connId: string, data: string): void {
  if (!port1 || !portReady) return
  try {
    const parsed = JSON.parse(data)
    if (parsed && typeof parsed === 'object') {
      if (parsed.t === 'ok' && typeof parsed.slot === 'number') {
        updateSeatStatus('seated', parsed.slot)
      } else if (parsed.t === 'full') {
        updateSeatStatus('full', 0)
      } else if (parsed.t === 'h') {
        triggerHapticPulse()
      }
    }
  } catch (_) {}
  try {
    port1.postMessage({ type: 'ck-ws-message', id: connId, data })
  } catch (_) {}
}

function deliverTvClosed(connId: string): void {
  activeConnIds.delete(connId)
  if (!port1 || !portReady) return
  try {
    port1.postMessage({ type: 'ck-ws-closed', id: connId })
  } catch (_) {}
}

function focusPhone(fromEnd = false): boolean {
  const frame = iframeRef.value
  if (!frame || !props.padConfig || hostError.value) return false
  try {
    frame.focus()
    frame.contentWindow?.focus()
  } catch (_) {}
  if (port1 && portReady) {
    try {
      port1.postMessage({ type: 'ck-focus-phone', fromEnd })
    } catch (_) {}
  }
  return true
}

watch(
  () => props.padConfig,
  (next) => {
    hostError.value = null
    if (!next) {
      teardownPort(true)
      lastKind = null
      lastHtml = ''
      lastLayoutJson = ''
      activeNonce.value = ''
      wrappedSrcdoc.value = ''
      updateSeatStatus('offline', 0)
      return
    }
    if (next.kind === 'layout') {
      let specJson = ''
      try { specJson = JSON.stringify(next.spec) } catch (_) {}
      if (lastKind === 'layout' && specJson === lastLayoutJson && activeNonce.value) {
        return
      }
      lastLayoutJson = specJson
      if (lastKind === 'layout' && portReady) {
        postLayoutSpecIfReady()
        return
      }
      teardownPort(true)
      lastKind = 'layout'
      lastHtml = ''
      wrappedSrcdoc.value = ''
      activeNonce.value = nextNonce()
      mountKey.value++
      updateSeatStatus('connecting', 0)
    } else {
      if (lastKind === 'html' && next.html === lastHtml && activeNonce.value) {
        return
      }
      teardownPort(true)
      lastKind = 'html'
      lastHtml = next.html
      lastLayoutJson = ''
      activeNonce.value = nextNonce()
      wrappedSrcdoc.value = wrapPadHtml(next.html, activeNonce.value, props.sessionStorageState)
      mountKey.value++
      updateSeatStatus('connecting', 0)
      emit('meta', { phase: null, orientationMode: 'portrait', orientation: 'portrait' })
    }
  },
  { immediate: true }
)

onMounted(() => {
  window.addEventListener('message', onWindowMessage)
})

onBeforeUnmount(() => {
  window.removeEventListener('message', onWindowMessage)
  if (hapticTimer) clearTimeout(hapticTimer)
  teardownPort(true)
})

defineExpose({
  deliverTvFrame,
  deliverTvClosed,
  focusPhone,
  triggerHapticPulse,
})
</script>

<template>
  <div class="ck-phone-unit" :class="orientation">
    <div class="ck-device-cue" aria-live="polite">
      <span class="ck-cue-label">PHONE CONTROLLER</span>
      <span class="ck-cue-status" :class="seatStatus">
        <span class="ck-cue-dot" aria-hidden="true"></span>
        <template v-if="seatStatus === 'seated'">P{{ seatNumber || 1 }} Connected</template>
        <template v-else-if="seatStatus === 'full'">Full</template>
        <template v-else>Connecting</template>
      </span>
    </div>

    <div
      class="ck-phone-bezel"
      :class="[orientation, { 'haptic-pulse': hapticPulse }]"
    >
      <div class="ck-phone-island" aria-hidden="true"></div>
      <div
        class="ck-phone-screen"
        :style="{ width: `${screenW}px`, height: `${screenH}px` }"
      >
        <div v-if="hostError" class="ck-phone-error">{{ hostError }}</div>
        <div v-else-if="!padConfig" class="ck-phone-loading">
          <span>Connecting phone controller…</span>
        </div>

        <iframe
          v-else-if="padConfig.kind === 'layout'"
          :key="`layout-${mountKey}`"
          ref="iframeRef"
          class="ck-phone-iframe"
          :src="padHostUrl"
          :title="`${gameTitle} companion phone controller`"
          sandbox="allow-scripts"
          :style="{
            width: `${logicalW}px`,
            height: `${logicalH}px`,
            transform: `scale(${scale})`,
          }"
        ></iframe>

        <iframe
          v-else
          :key="`html-${mountKey}`"
          ref="iframeRef"
          class="ck-phone-iframe"
          :srcdoc="wrappedSrcdoc"
          :title="`${gameTitle} companion phone controller`"
          sandbox="allow-scripts allow-forms"
          :style="{
            width: `${logicalW}px`,
            height: `${logicalH}px`,
            transform: `scale(${scale})`,
          }"
        ></iframe>
      </div>
    </div>
  </div>
</template>

<style scoped>
.ck-phone-unit {
  display: flex;
  flex-direction: column;
  align-items: center;
  flex: 0 0 auto;
  min-width: 0;
}

.ck-device-cue {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  width: 100%;
  padding: 0 6px 5px;
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 0.12em;
  text-transform: uppercase;
  color: rgba(164, 186, 218, 0.78);
  line-height: 1.2;
}

.ck-cue-label {
  white-space: nowrap;
}

.ck-cue-status {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  letter-spacing: 0.06em;
  color: #9bb4d8;
  white-space: nowrap;
}

.ck-cue-status.seated {
  color: #7cf0c8;
}

.ck-cue-status.full {
  color: #fca5a5;
}

.ck-cue-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: #64748b;
}

.ck-cue-status.seated .ck-cue-dot {
  background: #34d399;
  box-shadow: 0 0 7px rgba(52, 211, 153, 0.8);
}

.ck-cue-status.full .ck-cue-dot {
  background: #f87171;
}

/* Titanium-graphite iPhone bezel distinct from the TV frame */
.ck-phone-bezel {
  position: relative;
  border-radius: 30px;
  background: linear-gradient(160deg, #2b354a 0%, #141a26 42%, #0a0e16 100%);
  border: 1.5px solid rgba(255, 255, 255, 0.18);
  box-shadow:
    0 28px 68px rgba(0, 0, 0, 0.8),
    0 0 0 1px rgba(0, 0, 0, 0.65),
    inset 0 1px 0 rgba(255, 255, 255, 0.2);
  padding: 18px 9px 10px;
  transition: box-shadow 0.14s ease, border-color 0.14s ease;
}

.ck-phone-bezel.landscape {
  border-radius: 26px;
  padding: 9px 10px 9px 18px;
}

.ck-phone-bezel.haptic-pulse {
  border-color: rgba(124, 240, 200, 0.82);
  box-shadow:
    0 28px 68px rgba(0, 0, 0, 0.8),
    0 0 0 3px rgba(124, 240, 200, 0.4),
    0 0 28px rgba(124, 240, 200, 0.35),
    inset 0 1px 0 rgba(255, 255, 255, 0.28);
}

.ck-phone-island {
  position: absolute;
  background: #05070d;
  border: 1px solid rgba(255, 255, 255, 0.08);
  border-radius: 999px;
  z-index: 3;
  pointer-events: none;
}

.ck-phone-bezel.portrait .ck-phone-island {
  width: 58px;
  height: 7px;
  top: 6px;
  left: 50%;
  transform: translateX(-50%);
}

.ck-phone-bezel.landscape .ck-phone-island {
  width: 7px;
  height: 58px;
  left: 6px;
  top: 50%;
  transform: translateY(-50%);
}

.ck-phone-screen {
  position: relative;
  overflow: hidden;
  border-radius: 20px;
  background: #0b0d12;
  box-shadow: inset 0 0 0 1px rgba(0, 0, 0, 0.85);
}

.ck-phone-bezel.landscape .ck-phone-screen {
  border-radius: 17px;
}

.ck-phone-iframe {
  display: block;
  border: 0;
  transform-origin: top left;
  background: #0b0d12;
}

.ck-phone-loading,
.ck-phone-error {
  position: absolute;
  inset: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 16px;
  text-align: center;
  font-size: 12px;
  color: #9bb4d8;
}

.ck-phone-error {
  color: #fca5a5;
}

@media (prefers-reduced-motion: reduce) {
  .ck-phone-bezel {
    transition: none !important;
  }
}
</style>
