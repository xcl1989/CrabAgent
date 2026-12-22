import{R as w,b as Xn,e as d,j as _,a as Gn,r as Zn}from"./vendor-react-D_jXHvLo.js";function vr(e){if(typeof document>"u")return;let t=document.head||document.getElementsByTagName("head")[0],n=document.createElement("style");n.type="text/css",t.appendChild(n),n.styleSheet?n.styleSheet.cssText=e:n.appendChild(document.createTextNode(e))}const xr=e=>{switch(e){case"success":return kr;case"info":return _r;case"warning":return Mr;case"error":return Cr;default:return null}},br=Array(12).fill(0),wr=({visible:e,className:t})=>w.createElement("div",{className:["sonner-loading-wrapper",t].filter(Boolean).join(" "),"data-visible":e},w.createElement("div",{className:"sonner-spinner"},br.map((n,o)=>w.createElement("div",{className:"sonner-loading-bar",key:`spinner-bar-${o}`})))),kr=w.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 20 20",fill:"currentColor",height:"20",width:"20"},w.createElement("path",{fillRule:"evenodd",d:"M10 18a8 8 0 100-16 8 8 0 000 16zm3.857-9.809a.75.75 0 00-1.214-.882l-3.483 4.79-1.88-1.88a.75.75 0 10-1.06 1.061l2.5 2.5a.75.75 0 001.137-.089l4-5.5z",clipRule:"evenodd"})),Mr=w.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 24 24",fill:"currentColor",height:"20",width:"20"},w.createElement("path",{fillRule:"evenodd",d:"M9.401 3.003c1.155-2 4.043-2 5.197 0l7.355 12.748c1.154 2-.29 4.5-2.599 4.5H4.645c-2.309 0-3.752-2.5-2.598-4.5L9.4 3.003zM12 8.25a.75.75 0 01.75.75v3.75a.75.75 0 01-1.5 0V9a.75.75 0 01.75-.75zm0 8.25a.75.75 0 100-1.5.75.75 0 000 1.5z",clipRule:"evenodd"})),_r=w.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 20 20",fill:"currentColor",height:"20",width:"20"},w.createElement("path",{fillRule:"evenodd",d:"M18 10a8 8 0 11-16 0 8 8 0 0116 0zm-7-4a1 1 0 11-2 0 1 1 0 012 0zM9 9a.75.75 0 000 1.5h.253a.25.25 0 01.244.304l-.459 2.066A1.75 1.75 0 0010.747 15H11a.75.75 0 000-1.5h-.253a.25.25 0 01-.244-.304l.459-2.066A1.75 1.75 0 009.253 9H9z",clipRule:"evenodd"})),Cr=w.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 20 20",fill:"currentColor",height:"20",width:"20"},w.createElement("path",{fillRule:"evenodd",d:"M18 10a8 8 0 11-16 0 8 8 0 0116 0zm-8-5a.75.75 0 01.75.75v4.5a.75.75 0 01-1.5 0v-4.5A.75.75 0 0110 5zm0 10a1 1 0 100-2 1 1 0 000 2z",clipRule:"evenodd"})),Er=w.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",width:"12",height:"12",viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:"1.5",strokeLinecap:"round",strokeLinejoin:"round"},w.createElement("line",{x1:"18",y1:"6",x2:"6",y2:"18"}),w.createElement("line",{x1:"6",y1:"6",x2:"18",y2:"18"})),Nr=()=>{const[e,t]=w.useState(document.hidden);return w.useEffect(()=>{const n=()=>{t(document.hidden)};return document.addEventListener("visibilitychange",n),()=>window.removeEventListener("visibilitychange",n)},[]),e};let Wt=1;class Sr{constructor(){this.subscribe=t=>(this.subscribers.push(t),()=>{const n=this.subscribers.indexOf(t);this.subscribers.splice(n,1)}),this.publish=t=>{this.subscribers.forEach(n=>n(t))},this.addToast=t=>{this.publish(t),this.toasts=[...this.toasts,t]},this.create=t=>{var n;const{message:o,...r}=t,a=typeof(t==null?void 0:t.id)=="number"||((n=t.id)==null?void 0:n.length)>0?t.id:Wt++,i=this.toasts.find(u=>u.id===a),c=t.dismissible===void 0?!0:t.dismissible;return this.dismissedToasts.has(a)&&this.dismissedToasts.delete(a),i?this.toasts=this.toasts.map(u=>u.id===a?(this.publish({...u,...t,id:a,title:o}),{...u,...t,id:a,dismissible:c,title:o}):u):this.addToast({title:o,...r,dismissible:c,id:a}),a},this.dismiss=t=>(t?(this.dismissedToasts.add(t),requestAnimationFrame(()=>this.subscribers.forEach(n=>n({id:t,dismiss:!0})))):this.toasts.forEach(n=>{this.subscribers.forEach(o=>o({id:n.id,dismiss:!0}))}),t),this.message=(t,n)=>this.create({...n,message:t}),this.error=(t,n)=>this.create({...n,message:t,type:"error"}),this.success=(t,n)=>this.create({...n,type:"success",message:t}),this.info=(t,n)=>this.create({...n,type:"info",message:t}),this.warning=(t,n)=>this.create({...n,type:"warning",message:t}),this.loading=(t,n)=>this.create({...n,type:"loading",message:t}),this.promise=(t,n)=>{if(!n)return;let o;n.loading!==void 0&&(o=this.create({...n,promise:t,type:"loading",message:n.loading,description:typeof n.description!="function"?n.description:void 0}));const r=Promise.resolve(t instanceof Function?t():t);let a=o!==void 0,i;const c=r.then(async l=>{if(i=["resolve",l],w.isValidElement(l))a=!1,this.create({id:o,type:"default",message:l});else if(Ar(l)&&!l.ok){a=!1;const s=typeof n.error=="function"?await n.error(`HTTP error! status: ${l.status}`):n.error,p=typeof n.description=="function"?await n.description(`HTTP error! status: ${l.status}`):n.description,v=typeof s=="object"&&!w.isValidElement(s)?s:{message:s};this.create({id:o,type:"error",description:p,...v})}else if(l instanceof Error){a=!1;const s=typeof n.error=="function"?await n.error(l):n.error,p=typeof n.description=="function"?await n.description(l):n.description,v=typeof s=="object"&&!w.isValidElement(s)?s:{message:s};this.create({id:o,type:"error",description:p,...v})}else if(n.success!==void 0){a=!1;const s=typeof n.success=="function"?await n.success(l):n.success,p=typeof n.description=="function"?await n.description(l):n.description,v=typeof s=="object"&&!w.isValidElement(s)?s:{message:s};this.create({id:o,type:"success",description:p,...v})}}).catch(async l=>{if(i=["reject",l],n.error!==void 0){a=!1;const f=typeof n.error=="function"?await n.error(l):n.error,s=typeof n.description=="function"?await n.description(l):n.description,y=typeof f=="object"&&!w.isValidElement(f)?f:{message:f};this.create({id:o,type:"error",description:s,...y})}}).finally(()=>{a&&(this.dismiss(o),o=void 0),n.finally==null||n.finally.call(n)}),u=()=>new Promise((l,f)=>c.then(()=>i[0]==="reject"?f(i[1]):l(i[1])).catch(f));return typeof o!="string"&&typeof o!="number"?{unwrap:u}:Object.assign(o,{unwrap:u})},this.custom=(t,n)=>{const o=(n==null?void 0:n.id)||Wt++;return this.create({jsx:t(o),id:o,...n}),o},this.getActiveToasts=()=>this.toasts.filter(t=>!this.dismissedToasts.has(t.id)),this.subscribers=[],this.toasts=[],this.dismissedToasts=new Set}}const K=new Sr,Rr=(e,t)=>{const n=(t==null?void 0:t.id)||Wt++;return K.addToast({title:e,...t,id:n}),n},Ar=e=>e&&typeof e=="object"&&"ok"in e&&typeof e.ok=="boolean"&&"status"in e&&typeof e.status=="number",Tr=Rr,Pr=()=>K.toasts,Or=()=>K.getActiveToasts(),nu=Object.assign(Tr,{success:K.success,info:K.info,warning:K.warning,error:K.error,custom:K.custom,message:K.message,promise:K.promise,dismiss:K.dismiss,loading:K.loading},{getHistory:Pr,getToasts:Or});vr("[data-sonner-toaster][dir=ltr],html[dir=ltr]{--toast-icon-margin-start:-3px;--toast-icon-margin-end:4px;--toast-svg-margin-start:-1px;--toast-svg-margin-end:0px;--toast-button-margin-start:auto;--toast-button-margin-end:0;--toast-close-button-start:0;--toast-close-button-end:unset;--toast-close-button-transform:translate(-35%, -35%)}[data-sonner-toaster][dir=rtl],html[dir=rtl]{--toast-icon-margin-start:4px;--toast-icon-margin-end:-3px;--toast-svg-margin-start:0px;--toast-svg-margin-end:-1px;--toast-button-margin-start:0;--toast-button-margin-end:auto;--toast-close-button-start:unset;--toast-close-button-end:0;--toast-close-button-transform:translate(35%, -35%)}[data-sonner-toaster]{position:fixed;width:var(--width);font-family:ui-sans-serif,system-ui,-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,Helvetica Neue,Arial,Noto Sans,sans-serif,Apple Color Emoji,Segoe UI Emoji,Segoe UI Symbol,Noto Color Emoji;--gray1:hsl(0, 0%, 99%);--gray2:hsl(0, 0%, 97.3%);--gray3:hsl(0, 0%, 95.1%);--gray4:hsl(0, 0%, 93%);--gray5:hsl(0, 0%, 90.9%);--gray6:hsl(0, 0%, 88.7%);--gray7:hsl(0, 0%, 85.8%);--gray8:hsl(0, 0%, 78%);--gray9:hsl(0, 0%, 56.1%);--gray10:hsl(0, 0%, 52.3%);--gray11:hsl(0, 0%, 43.5%);--gray12:hsl(0, 0%, 9%);--border-radius:8px;box-sizing:border-box;padding:0;margin:0;list-style:none;outline:0;z-index:999999999;transition:transform .4s ease}@media (hover:none) and (pointer:coarse){[data-sonner-toaster][data-lifted=true]{transform:none}}[data-sonner-toaster][data-x-position=right]{right:var(--offset-right)}[data-sonner-toaster][data-x-position=left]{left:var(--offset-left)}[data-sonner-toaster][data-x-position=center]{left:50%;transform:translateX(-50%)}[data-sonner-toaster][data-y-position=top]{top:var(--offset-top)}[data-sonner-toaster][data-y-position=bottom]{bottom:var(--offset-bottom)}[data-sonner-toast]{--y:translateY(100%);--lift-amount:calc(var(--lift) * var(--gap));z-index:var(--z-index);position:absolute;opacity:0;transform:var(--y);touch-action:none;transition:transform .4s,opacity .4s,height .4s,box-shadow .2s;box-sizing:border-box;outline:0;overflow-wrap:anywhere}[data-sonner-toast][data-styled=true]{padding:16px;background:var(--normal-bg);border:1px solid var(--normal-border);color:var(--normal-text);border-radius:var(--border-radius);box-shadow:0 4px 12px rgba(0,0,0,.1);width:var(--width);font-size:13px;display:flex;align-items:center;gap:6px}[data-sonner-toast]:focus-visible{box-shadow:0 4px 12px rgba(0,0,0,.1),0 0 0 2px rgba(0,0,0,.2)}[data-sonner-toast][data-y-position=top]{top:0;--y:translateY(-100%);--lift:1;--lift-amount:calc(1 * var(--gap))}[data-sonner-toast][data-y-position=bottom]{bottom:0;--y:translateY(100%);--lift:-1;--lift-amount:calc(var(--lift) * var(--gap))}[data-sonner-toast][data-styled=true] [data-description]{font-weight:400;line-height:1.4;color:#3f3f3f}[data-rich-colors=true][data-sonner-toast][data-styled=true] [data-description]{color:inherit}[data-sonner-toaster][data-sonner-theme=dark] [data-description]{color:#e8e8e8}[data-sonner-toast][data-styled=true] [data-title]{font-weight:500;line-height:1.5;color:inherit}[data-sonner-toast][data-styled=true] [data-icon]{display:flex;height:16px;width:16px;position:relative;justify-content:flex-start;align-items:center;flex-shrink:0;margin-left:var(--toast-icon-margin-start);margin-right:var(--toast-icon-margin-end)}[data-sonner-toast][data-promise=true] [data-icon]>svg{opacity:0;transform:scale(.8);transform-origin:center;animation:sonner-fade-in .3s ease forwards}[data-sonner-toast][data-styled=true] [data-icon]>*{flex-shrink:0}[data-sonner-toast][data-styled=true] [data-icon] svg{margin-left:var(--toast-svg-margin-start);margin-right:var(--toast-svg-margin-end)}[data-sonner-toast][data-styled=true] [data-content]{display:flex;flex-direction:column;gap:2px}[data-sonner-toast][data-styled=true] [data-button]{border-radius:4px;padding-left:8px;padding-right:8px;height:24px;font-size:12px;color:var(--normal-bg);background:var(--normal-text);margin-left:var(--toast-button-margin-start);margin-right:var(--toast-button-margin-end);border:none;font-weight:500;cursor:pointer;outline:0;display:flex;align-items:center;flex-shrink:0;transition:opacity .4s,box-shadow .2s}[data-sonner-toast][data-styled=true] [data-button]:focus-visible{box-shadow:0 0 0 2px rgba(0,0,0,.4)}[data-sonner-toast][data-styled=true] [data-button]:first-of-type{margin-left:var(--toast-button-margin-start);margin-right:var(--toast-button-margin-end)}[data-sonner-toast][data-styled=true] [data-cancel]{color:var(--normal-text);background:rgba(0,0,0,.08)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast][data-styled=true] [data-cancel]{background:rgba(255,255,255,.3)}[data-sonner-toast][data-styled=true] [data-close-button]{position:absolute;left:var(--toast-close-button-start);right:var(--toast-close-button-end);top:0;height:20px;width:20px;display:flex;justify-content:center;align-items:center;padding:0;color:var(--gray12);background:var(--normal-bg);border:1px solid var(--gray4);transform:var(--toast-close-button-transform);border-radius:50%;cursor:pointer;z-index:1;transition:opacity .1s,background .2s,border-color .2s}[data-sonner-toast][data-styled=true] [data-close-button]:focus-visible{box-shadow:0 4px 12px rgba(0,0,0,.1),0 0 0 2px rgba(0,0,0,.2)}[data-sonner-toast][data-styled=true] [data-disabled=true]{cursor:not-allowed}[data-sonner-toast][data-styled=true]:hover [data-close-button]:hover{background:var(--gray2);border-color:var(--gray5)}[data-sonner-toast][data-swiping=true]::before{content:'';position:absolute;left:-100%;right:-100%;height:100%;z-index:-1}[data-sonner-toast][data-y-position=top][data-swiping=true]::before{bottom:50%;transform:scaleY(3) translateY(50%)}[data-sonner-toast][data-y-position=bottom][data-swiping=true]::before{top:50%;transform:scaleY(3) translateY(-50%)}[data-sonner-toast][data-swiping=false][data-removed=true]::before{content:'';position:absolute;inset:0;transform:scaleY(2)}[data-sonner-toast][data-expanded=true]::after{content:'';position:absolute;left:0;height:calc(var(--gap) + 1px);bottom:100%;width:100%}[data-sonner-toast][data-mounted=true]{--y:translateY(0);opacity:1}[data-sonner-toast][data-expanded=false][data-front=false]{--scale:var(--toasts-before) * 0.05 + 1;--y:translateY(calc(var(--lift-amount) * var(--toasts-before))) scale(calc(-1 * var(--scale)));height:var(--front-toast-height)}[data-sonner-toast]>*{transition:opacity .4s}[data-sonner-toast][data-x-position=right]{right:0}[data-sonner-toast][data-x-position=left]{left:0}[data-sonner-toast][data-expanded=false][data-front=false][data-styled=true]>*{opacity:0}[data-sonner-toast][data-visible=false]{opacity:0;pointer-events:none}[data-sonner-toast][data-mounted=true][data-expanded=true]{--y:translateY(calc(var(--lift) * var(--offset)));height:var(--initial-height)}[data-sonner-toast][data-removed=true][data-front=true][data-swipe-out=false]{--y:translateY(calc(var(--lift) * -100%));opacity:0}[data-sonner-toast][data-removed=true][data-front=false][data-swipe-out=false][data-expanded=true]{--y:translateY(calc(var(--lift) * var(--offset) + var(--lift) * -100%));opacity:0}[data-sonner-toast][data-removed=true][data-front=false][data-swipe-out=false][data-expanded=false]{--y:translateY(40%);opacity:0;transition:transform .5s,opacity .2s}[data-sonner-toast][data-removed=true][data-front=false]::before{height:calc(var(--initial-height) + 20%)}[data-sonner-toast][data-swiping=true]{transform:var(--y) translateY(var(--swipe-amount-y,0)) translateX(var(--swipe-amount-x,0));transition:none}[data-sonner-toast][data-swiped=true]{user-select:none}[data-sonner-toast][data-swipe-out=true][data-y-position=bottom],[data-sonner-toast][data-swipe-out=true][data-y-position=top]{animation-duration:.2s;animation-timing-function:ease-out;animation-fill-mode:forwards}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=left]{animation-name:swipe-out-left}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=right]{animation-name:swipe-out-right}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=up]{animation-name:swipe-out-up}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=down]{animation-name:swipe-out-down}@keyframes swipe-out-left{from{transform:var(--y) translateX(var(--swipe-amount-x));opacity:1}to{transform:var(--y) translateX(calc(var(--swipe-amount-x) - 100%));opacity:0}}@keyframes swipe-out-right{from{transform:var(--y) translateX(var(--swipe-amount-x));opacity:1}to{transform:var(--y) translateX(calc(var(--swipe-amount-x) + 100%));opacity:0}}@keyframes swipe-out-up{from{transform:var(--y) translateY(var(--swipe-amount-y));opacity:1}to{transform:var(--y) translateY(calc(var(--swipe-amount-y) - 100%));opacity:0}}@keyframes swipe-out-down{from{transform:var(--y) translateY(var(--swipe-amount-y));opacity:1}to{transform:var(--y) translateY(calc(var(--swipe-amount-y) + 100%));opacity:0}}@media (max-width:600px){[data-sonner-toaster]{position:fixed;right:var(--mobile-offset-right);left:var(--mobile-offset-left);width:100%}[data-sonner-toaster][dir=rtl]{left:calc(var(--mobile-offset-left) * -1)}[data-sonner-toaster] [data-sonner-toast]{left:0;right:0;width:calc(100% - var(--mobile-offset-left) * 2)}[data-sonner-toaster][data-x-position=left]{left:var(--mobile-offset-left)}[data-sonner-toaster][data-y-position=bottom]{bottom:var(--mobile-offset-bottom)}[data-sonner-toaster][data-y-position=top]{top:var(--mobile-offset-top)}[data-sonner-toaster][data-x-position=center]{left:var(--mobile-offset-left);right:var(--mobile-offset-right);transform:none}}[data-sonner-toaster][data-sonner-theme=light]{--normal-bg:#fff;--normal-border:var(--gray4);--normal-text:var(--gray12);--success-bg:hsl(143, 85%, 96%);--success-border:hsl(145, 92%, 87%);--success-text:hsl(140, 100%, 27%);--info-bg:hsl(208, 100%, 97%);--info-border:hsl(221, 91%, 93%);--info-text:hsl(210, 92%, 45%);--warning-bg:hsl(49, 100%, 97%);--warning-border:hsl(49, 91%, 84%);--warning-text:hsl(31, 92%, 45%);--error-bg:hsl(359, 100%, 97%);--error-border:hsl(359, 100%, 94%);--error-text:hsl(360, 100%, 45%)}[data-sonner-toaster][data-sonner-theme=light] [data-sonner-toast][data-invert=true]{--normal-bg:#000;--normal-border:hsl(0, 0%, 20%);--normal-text:var(--gray1)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast][data-invert=true]{--normal-bg:#fff;--normal-border:var(--gray3);--normal-text:var(--gray12)}[data-sonner-toaster][data-sonner-theme=dark]{--normal-bg:#000;--normal-bg-hover:hsl(0, 0%, 12%);--normal-border:hsl(0, 0%, 20%);--normal-border-hover:hsl(0, 0%, 25%);--normal-text:var(--gray1);--success-bg:hsl(150, 100%, 6%);--success-border:hsl(147, 100%, 12%);--success-text:hsl(150, 86%, 65%);--info-bg:hsl(215, 100%, 6%);--info-border:hsl(223, 43%, 17%);--info-text:hsl(216, 87%, 65%);--warning-bg:hsl(64, 100%, 6%);--warning-border:hsl(60, 100%, 9%);--warning-text:hsl(46, 87%, 65%);--error-bg:hsl(358, 76%, 10%);--error-border:hsl(357, 89%, 16%);--error-text:hsl(358, 100%, 81%)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast] [data-close-button]{background:var(--normal-bg);border-color:var(--normal-border);color:var(--normal-text)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast] [data-close-button]:hover{background:var(--normal-bg-hover);border-color:var(--normal-border-hover)}[data-rich-colors=true][data-sonner-toast][data-type=success]{background:var(--success-bg);border-color:var(--success-border);color:var(--success-text)}[data-rich-colors=true][data-sonner-toast][data-type=success] [data-close-button]{background:var(--success-bg);border-color:var(--success-border);color:var(--success-text)}[data-rich-colors=true][data-sonner-toast][data-type=info]{background:var(--info-bg);border-color:var(--info-border);color:var(--info-text)}[data-rich-colors=true][data-sonner-toast][data-type=info] [data-close-button]{background:var(--info-bg);border-color:var(--info-border);color:var(--info-text)}[data-rich-colors=true][data-sonner-toast][data-type=warning]{background:var(--warning-bg);border-color:var(--warning-border);color:var(--warning-text)}[data-rich-colors=true][data-sonner-toast][data-type=warning] [data-close-button]{background:var(--warning-bg);border-color:var(--warning-border);color:var(--warning-text)}[data-rich-colors=true][data-sonner-toast][data-type=error]{background:var(--error-bg);border-color:var(--error-border);color:var(--error-text)}[data-rich-colors=true][data-sonner-toast][data-type=error] [data-close-button]{background:var(--error-bg);border-color:var(--error-border);color:var(--error-text)}.sonner-loading-wrapper{--size:16px;height:var(--size);width:var(--size);position:absolute;inset:0;z-index:10}.sonner-loading-wrapper[data-visible=false]{transform-origin:center;animation:sonner-fade-out .2s ease forwards}.sonner-spinner{position:relative;top:50%;left:50%;height:var(--size);width:var(--size)}.sonner-loading-bar{animation:sonner-spin 1.2s linear infinite;background:var(--gray11);border-radius:6px;height:8%;left:-10%;position:absolute;top:-3.9%;width:24%}.sonner-loading-bar:first-child{animation-delay:-1.2s;transform:rotate(.0001deg) translate(146%)}.sonner-loading-bar:nth-child(2){animation-delay:-1.1s;transform:rotate(30deg) translate(146%)}.sonner-loading-bar:nth-child(3){animation-delay:-1s;transform:rotate(60deg) translate(146%)}.sonner-loading-bar:nth-child(4){animation-delay:-.9s;transform:rotate(90deg) translate(146%)}.sonner-loading-bar:nth-child(5){animation-delay:-.8s;transform:rotate(120deg) translate(146%)}.sonner-loading-bar:nth-child(6){animation-delay:-.7s;transform:rotate(150deg) translate(146%)}.sonner-loading-bar:nth-child(7){animation-delay:-.6s;transform:rotate(180deg) translate(146%)}.sonner-loading-bar:nth-child(8){animation-delay:-.5s;transform:rotate(210deg) translate(146%)}.sonner-loading-bar:nth-child(9){animation-delay:-.4s;transform:rotate(240deg) translate(146%)}.sonner-loading-bar:nth-child(10){animation-delay:-.3s;transform:rotate(270deg) translate(146%)}.sonner-loading-bar:nth-child(11){animation-delay:-.2s;transform:rotate(300deg) translate(146%)}.sonner-loading-bar:nth-child(12){animation-delay:-.1s;transform:rotate(330deg) translate(146%)}@keyframes sonner-fade-in{0%{opacity:0;transform:scale(.8)}100%{opacity:1;transform:scale(1)}}@keyframes sonner-fade-out{0%{opacity:1;transform:scale(1)}100%{opacity:0;transform:scale(.8)}}@keyframes sonner-spin{0%{opacity:1}100%{opacity:.15}}@media (prefers-reduced-motion){.sonner-loading-bar,[data-sonner-toast],[data-sonner-toast]>*{transition:none!important;animation:none!important}}.sonner-loader{position:absolute;top:50%;left:50%;transform:translate(-50%,-50%);transform-origin:center;transition:opacity .2s,transform .2s}.sonner-loader[data-visible=false]{opacity:0;transform:scale(.8) translate(-50%,-50%)}");function it(e){return e.label!==void 0}const Dr=3,$r="24px",Lr="16px",kn=4e3,Ir=356,jr=14,zr=45,Fr=200;function fe(...e){return e.filter(Boolean).join(" ")}function Hr(e){const[t,n]=e.split("-"),o=[];return t&&o.push(t),n&&o.push(n),o}const Br=e=>{var t,n,o,r,a,i,c,u,l;const{invert:f,toast:s,unstyled:p,interacting:y,setHeights:v,visibleToasts:m,heights:x,index:g,toasts:b,expanded:M,removeToast:k,defaultRichColors:C,closeButton:N,style:E,cancelButtonStyle:O,actionButtonStyle:j,className:$="",descriptionClassName:z="",duration:F,position:D,gap:I,expandByDefault:q,classNames:S,icons:T,closeButtonAriaLabel:R="Close toast"}=e,[H,W]=w.useState(null),[re,Le]=w.useState(null),[P,V]=w.useState(!1),[B,G]=w.useState(!1),[ge,L]=w.useState(!1),[ve,Se]=w.useState(!1),[Re,xe]=w.useState(!1),[Ae,Ie]=w.useState(0),[Tt,nt]=w.useState(0),Te=w.useRef(s.duration||F||kn),ot=w.useRef(null),Z=w.useRef(null),cr=g===0,lr=g+1<=m,ee=s.type,je=s.dismissible!==!1,dr=s.className||"",ur=s.descriptionClassName||"",rt=w.useMemo(()=>x.findIndex(A=>A.toastId===s.id)||0,[x,s.id]),fr=w.useMemo(()=>{var A;return(A=s.closeButton)!=null?A:N},[s.closeButton,N]),yn=w.useMemo(()=>s.duration||F||kn,[s.duration,F]),Pt=w.useRef(0),ze=w.useRef(0),mn=w.useRef(0),Fe=w.useRef(null),[hr,pr]=D.split("-"),gn=w.useMemo(()=>x.reduce((A,U,X)=>X>=rt?A:A+U.height,0),[x,rt]),vn=Nr(),yr=s.invert||f,Ot=ee==="loading";ze.current=w.useMemo(()=>rt*I+gn,[rt,gn]),w.useEffect(()=>{Te.current=yn},[yn]),w.useEffect(()=>{V(!0)},[]),w.useEffect(()=>{const A=Z.current;if(A){const U=A.getBoundingClientRect().height;return nt(U),v(X=>[{toastId:s.id,height:U,position:s.position},...X]),()=>v(X=>X.filter(te=>te.toastId!==s.id))}},[v,s.id]),w.useLayoutEffect(()=>{if(!P)return;const A=Z.current,U=A.style.height;A.style.height="auto";const X=A.getBoundingClientRect().height;A.style.height=U,nt(X),v(te=>te.find(Y=>Y.toastId===s.id)?te.map(Y=>Y.toastId===s.id?{...Y,height:X}:Y):[{toastId:s.id,height:X,position:s.position},...te])},[P,s.title,s.description,v,s.id,s.jsx,s.action,s.cancel]);const Me=w.useCallback(()=>{G(!0),Ie(ze.current),v(A=>A.filter(U=>U.toastId!==s.id)),setTimeout(()=>{k(s)},Fr)},[s,k,v,ze]);w.useEffect(()=>{if(s.promise&&ee==="loading"||s.duration===1/0||s.type==="loading")return;let A;return M||y||vn?(()=>{if(mn.current<Pt.current){const te=new Date().getTime()-Pt.current;Te.current=Te.current-te}mn.current=new Date().getTime()})():(()=>{Te.current!==1/0&&(Pt.current=new Date().getTime(),A=setTimeout(()=>{s.onAutoClose==null||s.onAutoClose.call(s,s),Me()},Te.current))})(),()=>clearTimeout(A)},[M,y,s,ee,vn,Me]),w.useEffect(()=>{s.delete&&(Me(),s.onDismiss==null||s.onDismiss.call(s,s))},[Me,s.delete]);function mr(){var A;if(T!=null&&T.loading){var U;return w.createElement("div",{className:fe(S==null?void 0:S.loader,s==null||(U=s.classNames)==null?void 0:U.loader,"sonner-loader"),"data-visible":ee==="loading"},T.loading)}return w.createElement(wr,{className:fe(S==null?void 0:S.loader,s==null||(A=s.classNames)==null?void 0:A.loader),visible:ee==="loading"})}const gr=s.icon||(T==null?void 0:T[ee])||xr(ee);var xn,bn;return w.createElement("li",{tabIndex:0,ref:Z,className:fe($,dr,S==null?void 0:S.toast,s==null||(t=s.classNames)==null?void 0:t.toast,S==null?void 0:S.default,S==null?void 0:S[ee],s==null||(n=s.classNames)==null?void 0:n[ee]),"data-sonner-toast":"","data-rich-colors":(xn=s.richColors)!=null?xn:C,"data-styled":!(s.jsx||s.unstyled||p),"data-mounted":P,"data-promise":!!s.promise,"data-swiped":Re,"data-removed":B,"data-visible":lr,"data-y-position":hr,"data-x-position":pr,"data-index":g,"data-front":cr,"data-swiping":ge,"data-dismissible":je,"data-type":ee,"data-invert":yr,"data-swipe-out":ve,"data-swipe-direction":re,"data-expanded":!!(M||q&&P),"data-testid":s.testId,style:{"--index":g,"--toasts-before":g,"--z-index":b.length-g,"--offset":`${B?Ae:ze.current}px`,"--initial-height":q?"auto":`${Tt}px`,...E,...s.style},onDragEnd:()=>{L(!1),W(null),Fe.current=null},onPointerDown:A=>{A.button!==2&&(Ot||!je||(ot.current=new Date,Ie(ze.current),A.target.setPointerCapture(A.pointerId),A.target.tagName!=="BUTTON"&&(L(!0),Fe.current={x:A.clientX,y:A.clientY})))},onPointerUp:()=>{var A,U,X;if(ve||!je)return;Fe.current=null;const te=Number(((A=Z.current)==null?void 0:A.style.getPropertyValue("--swipe-amount-x").replace("px",""))||0),at=Number(((U=Z.current)==null?void 0:U.style.getPropertyValue("--swipe-amount-y").replace("px",""))||0),Y=new Date().getTime()-((X=ot.current)==null?void 0:X.getTime()),ae=H==="x"?te:at,st=Math.abs(ae)/Y;if(Math.abs(ae)>=zr||st>.11){Ie(ze.current),s.onDismiss==null||s.onDismiss.call(s,s),Le(H==="x"?te>0?"right":"left":at>0?"down":"up"),Me(),Se(!0);return}else{var se,ie;(se=Z.current)==null||se.style.setProperty("--swipe-amount-x","0px"),(ie=Z.current)==null||ie.style.setProperty("--swipe-amount-y","0px")}xe(!1),L(!1),W(null)},onPointerMove:A=>{var U,X,te;if(!Fe.current||!je||((U=window.getSelection())==null?void 0:U.toString().length)>0)return;const Y=A.clientY-Fe.current.y,ae=A.clientX-Fe.current.x;var st;const se=(st=e.swipeDirections)!=null?st:Hr(D);!H&&(Math.abs(ae)>1||Math.abs(Y)>1)&&W(Math.abs(ae)>Math.abs(Y)?"x":"y");let ie={x:0,y:0};const wn=Pe=>1/(1.5+Math.abs(Pe)/20);if(H==="y"){if(se.includes("top")||se.includes("bottom"))if(se.includes("top")&&Y<0||se.includes("bottom")&&Y>0)ie.y=Y;else{const Pe=Y*wn(Y);ie.y=Math.abs(Pe)<Math.abs(Y)?Pe:Y}}else if(H==="x"&&(se.includes("left")||se.includes("right")))if(se.includes("left")&&ae<0||se.includes("right")&&ae>0)ie.x=ae;else{const Pe=ae*wn(ae);ie.x=Math.abs(Pe)<Math.abs(ae)?Pe:ae}(Math.abs(ie.x)>0||Math.abs(ie.y)>0)&&xe(!0),(X=Z.current)==null||X.style.setProperty("--swipe-amount-x",`${ie.x}px`),(te=Z.current)==null||te.style.setProperty("--swipe-amount-y",`${ie.y}px`)}},fr&&!s.jsx&&ee!=="loading"?w.createElement("button",{"aria-label":R,"data-disabled":Ot,"data-close-button":!0,onClick:Ot||!je?()=>{}:()=>{Me(),s.onDismiss==null||s.onDismiss.call(s,s)},className:fe(S==null?void 0:S.closeButton,s==null||(o=s.classNames)==null?void 0:o.closeButton)},(bn=T==null?void 0:T.close)!=null?bn:Er):null,(ee||s.icon||s.promise)&&s.icon!==null&&((T==null?void 0:T[ee])!==null||s.icon)?w.createElement("div",{"data-icon":"",className:fe(S==null?void 0:S.icon,s==null||(r=s.classNames)==null?void 0:r.icon)},s.promise||s.type==="loading"&&!s.icon?s.icon||mr():null,s.type!=="loading"?gr:null):null,w.createElement("div",{"data-content":"",className:fe(S==null?void 0:S.content,s==null||(a=s.classNames)==null?void 0:a.content)},w.createElement("div",{"data-title":"",className:fe(S==null?void 0:S.title,s==null||(i=s.classNames)==null?void 0:i.title)},s.jsx?s.jsx:typeof s.title=="function"?s.title():s.title),s.description?w.createElement("div",{"data-description":"",className:fe(z,ur,S==null?void 0:S.description,s==null||(c=s.classNames)==null?void 0:c.description)},typeof s.description=="function"?s.description():s.description):null),w.isValidElement(s.cancel)?s.cancel:s.cancel&&it(s.cancel)?w.createElement("button",{"data-button":!0,"data-cancel":!0,style:s.cancelButtonStyle||O,onClick:A=>{it(s.cancel)&&je&&(s.cancel.onClick==null||s.cancel.onClick.call(s.cancel,A),Me())},className:fe(S==null?void 0:S.cancelButton,s==null||(u=s.classNames)==null?void 0:u.cancelButton)},s.cancel.label):null,w.isValidElement(s.action)?s.action:s.action&&it(s.action)?w.createElement("button",{"data-button":!0,"data-action":!0,style:s.actionButtonStyle||j,onClick:A=>{it(s.action)&&(s.action.onClick==null||s.action.onClick.call(s.action,A),!A.defaultPrevented&&Me())},className:fe(S==null?void 0:S.actionButton,s==null||(l=s.classNames)==null?void 0:l.actionButton)},s.action.label):null)};function Mn(){if(typeof window>"u"||typeof document>"u")return"ltr";const e=document.documentElement.getAttribute("dir");return e==="auto"||!e?window.getComputedStyle(document.documentElement).direction:e}function Vr(e,t){const n={};return[e,t].forEach((o,r)=>{const a=r===1,i=a?"--mobile-offset":"--offset",c=a?Lr:$r;function u(l){["top","right","bottom","left"].forEach(f=>{n[`${i}-${f}`]=typeof l=="number"?`${l}px`:l})}typeof o=="number"||typeof o=="string"?u(o):typeof o=="object"?["top","right","bottom","left"].forEach(l=>{o[l]===void 0?n[`${i}-${l}`]=c:n[`${i}-${l}`]=typeof o[l]=="number"?`${o[l]}px`:o[l]}):u(c)}),n}const ou=w.forwardRef(function(t,n){const{id:o,invert:r,position:a="bottom-right",hotkey:i=["altKey","KeyT"],expand:c,closeButton:u,className:l,offset:f,mobileOffset:s,theme:p="light",richColors:y,duration:v,style:m,visibleToasts:x=Dr,toastOptions:g,dir:b=Mn(),gap:M=jr,icons:k,containerAriaLabel:C="Notifications"}=t,[N,E]=w.useState([]),O=w.useMemo(()=>o?N.filter(P=>P.toasterId===o):N.filter(P=>!P.toasterId),[N,o]),j=w.useMemo(()=>Array.from(new Set([a].concat(O.filter(P=>P.position).map(P=>P.position)))),[O,a]),[$,z]=w.useState([]),[F,D]=w.useState(!1),[I,q]=w.useState(!1),[S,T]=w.useState(p!=="system"?p:typeof window<"u"&&window.matchMedia&&window.matchMedia("(prefers-color-scheme: dark)").matches?"dark":"light"),R=w.useRef(null),H=i.join("+").replace(/Key/g,"").replace(/Digit/g,""),W=w.useRef(null),re=w.useRef(!1),Le=w.useCallback(P=>{E(V=>{var B;return(B=V.find(G=>G.id===P.id))!=null&&B.delete||K.dismiss(P.id),V.filter(({id:G})=>G!==P.id)})},[]);return w.useEffect(()=>K.subscribe(P=>{if(P.dismiss){requestAnimationFrame(()=>{E(V=>V.map(B=>B.id===P.id?{...B,delete:!0}:B))});return}setTimeout(()=>{Xn.flushSync(()=>{E(V=>{const B=V.findIndex(G=>G.id===P.id);return B!==-1?[...V.slice(0,B),{...V[B],...P},...V.slice(B+1)]:[P,...V]})})})}),[N]),w.useEffect(()=>{if(p!=="system"){T(p);return}if(p==="system"&&(window.matchMedia&&window.matchMedia("(prefers-color-scheme: dark)").matches?T("dark"):T("light")),typeof window>"u")return;const P=window.matchMedia("(prefers-color-scheme: dark)");try{P.addEventListener("change",({matches:V})=>{T(V?"dark":"light")})}catch{P.addListener(({matches:B})=>{try{T(B?"dark":"light")}catch(G){console.error(G)}})}},[p]),w.useEffect(()=>{N.length<=1&&D(!1)},[N]),w.useEffect(()=>{const P=V=>{var B;if(i.every(L=>V[L]||V.code===L)){var ge;D(!0),(ge=R.current)==null||ge.focus()}V.code==="Escape"&&(document.activeElement===R.current||(B=R.current)!=null&&B.contains(document.activeElement))&&D(!1)};return document.addEventListener("keydown",P),()=>document.removeEventListener("keydown",P)},[i]),w.useEffect(()=>{if(R.current)return()=>{W.current&&(W.current.focus({preventScroll:!0}),W.current=null,re.current=!1)}},[R.current]),w.createElement("section",{ref:n,"aria-label":`${C} ${H}`,tabIndex:-1,"aria-live":"polite","aria-relevant":"additions text","aria-atomic":"false",suppressHydrationWarning:!0},j.map((P,V)=>{var B;const[G,ge]=P.split("-");return O.length?w.createElement("ol",{key:P,dir:b==="auto"?Mn():b,tabIndex:-1,ref:R,className:l,"data-sonner-toaster":!0,"data-sonner-theme":S,"data-y-position":G,"data-x-position":ge,style:{"--front-toast-height":`${((B=$[0])==null?void 0:B.height)||0}px`,"--width":`${Ir}px`,"--gap":`${M}px`,...m,...Vr(f,s)},onBlur:L=>{re.current&&!L.currentTarget.contains(L.relatedTarget)&&(re.current=!1,W.current&&(W.current.focus({preventScroll:!0}),W.current=null))},onFocus:L=>{L.target instanceof HTMLElement&&L.target.dataset.dismissible==="false"||re.current||(re.current=!0,W.current=L.relatedTarget)},onMouseEnter:()=>D(!0),onMouseMove:()=>D(!0),onMouseLeave:()=>{I||D(!1)},onDragEnd:()=>D(!1),onPointerDown:L=>{L.target instanceof HTMLElement&&L.target.dataset.dismissible==="false"||q(!0)},onPointerUp:()=>q(!1)},O.filter(L=>!L.position&&V===0||L.position===P).map((L,ve)=>{var Se,Re;return w.createElement(Br,{key:L.id,icons:k,index:ve,toast:L,defaultRichColors:y,duration:(Se=g==null?void 0:g.duration)!=null?Se:v,className:g==null?void 0:g.className,descriptionClassName:g==null?void 0:g.descriptionClassName,invert:r,visibleToasts:x,closeButton:(Re=g==null?void 0:g.closeButton)!=null?Re:u,interacting:I,position:P,style:g==null?void 0:g.style,unstyled:g==null?void 0:g.unstyled,classNames:g==null?void 0:g.classNames,cancelButtonStyle:g==null?void 0:g.cancelButtonStyle,actionButtonStyle:g==null?void 0:g.actionButtonStyle,closeButtonAriaLabel:g==null?void 0:g.closeButtonAriaLabel,removeToast:Le,toasts:O.filter(xe=>xe.position==L.position),heights:$.filter(xe=>xe.position==L.position),setHeights:z,expandByDefault:c,gap:M,expanded:F,swipeDirections:t.swipeDirections})})):null}))});/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Wr=e=>e.replace(/([a-z0-9])([A-Z])/g,"$1-$2").toLowerCase(),Kn=(...e)=>e.filter((t,n,o)=>!!t&&t.trim()!==""&&o.indexOf(t)===n).join(" ").trim();/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */var qr={xmlns:"http://www.w3.org/2000/svg",width:24,height:24,viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:2,strokeLinecap:"round",strokeLinejoin:"round"};/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ur=d.forwardRef(({color:e="currentColor",size:t=24,strokeWidth:n=2,absoluteStrokeWidth:o,className:r="",children:a,iconNode:i,...c},u)=>d.createElement("svg",{ref:u,...qr,width:t,height:t,stroke:e,strokeWidth:o?Number(n)*24/Number(t):n,className:Kn("lucide",r),...c},[...i.map(([l,f])=>d.createElement(l,f)),...Array.isArray(a)?a:[a]]));/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const h=(e,t)=>{const n=d.forwardRef(({className:o,...r},a)=>d.createElement(Ur,{ref:a,iconNode:t,className:Kn(`lucide-${Wr(e)}`,o),...r}));return n.displayName=`${e}`,n};/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Yr=[["circle",{cx:"16",cy:"4",r:"1",key:"1grugj"}],["path",{d:"m18 19 1-7-6 1",key:"r0i19z"}],["path",{d:"m5 8 3-3 5.5 3-2.36 3.5",key:"9ptxx2"}],["path",{d:"M4.24 14.5a5 5 0 0 0 6.88 6",key:"10kmtu"}],["path",{d:"M13.76 17.5a5 5 0 0 0-6.88-6",key:"2qq6rc"}]],ru=h("Accessibility",Yr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Xr=[["path",{d:"M22 12h-2.48a2 2 0 0 0-1.93 1.46l-2.35 8.36a.25.25 0 0 1-.48 0L9.24 2.18a.25.25 0 0 0-.48 0l-2.35 8.36A2 2 0 0 1 4.49 12H2",key:"169zse"}]],au=h("Activity",Xr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Gr=[["rect",{width:"20",height:"5",x:"2",y:"3",rx:"1",key:"1wp1u1"}],["path",{d:"M4 8v11a2 2 0 0 0 2 2h2",key:"tvwodi"}],["path",{d:"M20 8v11a2 2 0 0 1-2 2h-2",key:"1gkqxj"}],["path",{d:"m9 15 3-3 3 3",key:"1pd0qc"}],["path",{d:"M12 12v9",key:"192myk"}]],su=h("ArchiveRestore",Gr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Zr=[["rect",{width:"20",height:"5",x:"2",y:"3",rx:"1",key:"1wp1u1"}],["path",{d:"M4 8v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8",key:"1s80jp"}],["path",{d:"M10 12h4",key:"a56b0p"}]],iu=h("Archive",Zr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Kr=[["path",{d:"m3 16 4 4 4-4",key:"1co6wj"}],["path",{d:"M7 20V4",key:"1yoxec"}],["path",{d:"m21 8-4-4-4 4",key:"1c9v7m"}],["path",{d:"M17 4v16",key:"7dpous"}]],cu=h("ArrowDownUp",Kr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Qr=[["path",{d:"M12 5v14",key:"s699le"}],["path",{d:"m19 12-7 7-7-7",key:"1idqje"}]],lu=h("ArrowDown",Qr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Jr=[["path",{d:"m12 19-7-7 7-7",key:"1l729n"}],["path",{d:"M19 12H5",key:"x3x0zl"}]],du=h("ArrowLeft",Jr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ea=[["path",{d:"m16 3 4 4-4 4",key:"1x1c3m"}],["path",{d:"M20 7H4",key:"zbl0bi"}],["path",{d:"m8 21-4-4 4-4",key:"h9nckh"}],["path",{d:"M4 17h16",key:"g4d7ey"}]],uu=h("ArrowRightLeft",ea);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ta=[["path",{d:"M5 12h14",key:"1ays0h"}],["path",{d:"m12 5 7 7-7 7",key:"xquz4c"}]],fu=h("ArrowRight",ta);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const na=[["path",{d:"M7 7h10v10",key:"1tivn9"}],["path",{d:"M7 17 17 7",key:"1vkiza"}]],hu=h("ArrowUpRight",na);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const oa=[["path",{d:"m5 12 7-7 7 7",key:"hav0vg"}],["path",{d:"M12 19V5",key:"x0mq9r"}]],pu=h("ArrowUp",oa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ra=[["path",{d:"M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 1 6.74 0 4 4 0 0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 0 0 1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76Z",key:"3c2336"}],["path",{d:"m9 12 2 2 4-4",key:"dzmm74"}]],yu=h("BadgeCheck",ra);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const aa=[["path",{d:"M10.268 21a2 2 0 0 0 3.464 0",key:"vwvbt9"}],["path",{d:"M3.262 15.326A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326",key:"11g9vi"}]],mu=h("Bell",aa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const sa=[["path",{d:"M6 12h9a4 4 0 0 1 0 8H7a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1h7a4 4 0 0 1 0 8",key:"mg9rjx"}]],gu=h("Bold",sa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ia=[["path",{d:"M12 8V4H8",key:"hb8ula"}],["rect",{width:"16",height:"12",x:"4",y:"8",rx:"2",key:"enze0r"}],["path",{d:"M2 14h2",key:"vft8re"}],["path",{d:"M20 14h2",key:"4cs60a"}],["path",{d:"M15 13v2",key:"1xurst"}],["path",{d:"M9 13v2",key:"rq6x2g"}]],vu=h("Bot",ia);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ca=[["path",{d:"M12 5a3 3 0 1 0-5.997.125 4 4 0 0 0-2.526 5.77 4 4 0 0 0 .556 6.588A4 4 0 1 0 12 18Z",key:"l5xja"}],["path",{d:"M12 5a3 3 0 1 1 5.997.125 4 4 0 0 1 2.526 5.77 4 4 0 0 1-.556 6.588A4 4 0 1 1 12 18Z",key:"ep3f8r"}],["path",{d:"M15 13a4.5 4.5 0 0 1-3-4 4.5 4.5 0 0 1-3 4",key:"1p4c4q"}],["path",{d:"M17.599 6.5a3 3 0 0 0 .399-1.375",key:"tmeiqw"}],["path",{d:"M6.003 5.125A3 3 0 0 0 6.401 6.5",key:"105sqy"}],["path",{d:"M3.477 10.896a4 4 0 0 1 .585-.396",key:"ql3yin"}],["path",{d:"M19.938 10.5a4 4 0 0 1 .585.396",key:"1qfode"}],["path",{d:"M6 18a4 4 0 0 1-1.967-.516",key:"2e4loj"}],["path",{d:"M19.967 17.484A4 4 0 0 1 18 18",key:"159ez6"}]],xu=h("Brain",ca);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const la=[["path",{d:"M8 2v4",key:"1cmpym"}],["path",{d:"M16 2v4",key:"4m81vk"}],["rect",{width:"18",height:"18",x:"3",y:"4",rx:"2",key:"1hopcy"}],["path",{d:"M3 10h18",key:"8toen8"}],["path",{d:"M8 14h.01",key:"6423bh"}],["path",{d:"M12 14h.01",key:"1etili"}],["path",{d:"M16 14h.01",key:"1gbofw"}],["path",{d:"M8 18h.01",key:"lrp35t"}],["path",{d:"M12 18h.01",key:"mhygvu"}],["path",{d:"M16 18h.01",key:"kzsmim"}]],bu=h("CalendarDays",la);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const da=[["path",{d:"M8 2v4",key:"1cmpym"}],["path",{d:"M16 2v4",key:"4m81vk"}],["rect",{width:"18",height:"18",x:"3",y:"4",rx:"2",key:"1hopcy"}],["path",{d:"M3 10h18",key:"8toen8"}]],wu=h("Calendar",da);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ua=[["path",{d:"M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z",key:"1tc9qg"}],["circle",{cx:"12",cy:"13",r:"3",key:"1vg3eu"}]],ku=h("Camera",ua);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const fa=[["path",{d:"M12 5c.67 0 1.35.09 2 .26 1.78-2 5.03-2.84 6.42-2.26 1.4.58-.42 7-.42 7 .57 1.07 1 2.24 1 3.44C21 17.9 16.97 21 12 21s-9-3-9-7.56c0-1.25.5-2.4 1-3.44 0 0-1.89-6.42-.5-7 1.39-.58 4.72.23 6.5 2.23A9.04 9.04 0 0 1 12 5Z",key:"x6xyqk"}],["path",{d:"M8 14v.5",key:"1nzgdb"}],["path",{d:"M16 14v.5",key:"1lajdz"}],["path",{d:"M11.25 16.25h1.5L12 17l-.75-.75Z",key:"12kq1m"}]],Mu=h("Cat",fa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ha=[["path",{d:"M3 3v16a2 2 0 0 0 2 2h16",key:"c24i48"}],["path",{d:"M18 17V9",key:"2bz60n"}],["path",{d:"M13 17V5",key:"1frdt8"}],["path",{d:"M8 17v-3",key:"17ska0"}]],_u=h("ChartColumn",ha);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const pa=[["path",{d:"M20 6 9 17l-5-5",key:"1gmf2c"}]],Cu=h("Check",pa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ya=[["path",{d:"m6 9 6 6 6-6",key:"qrunsl"}]],Eu=h("ChevronDown",ya);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ma=[["path",{d:"m15 18-6-6 6-6",key:"1wnfg3"}]],Nu=h("ChevronLeft",ma);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ga=[["path",{d:"m9 18 6-6-6-6",key:"mthhwq"}]],Su=h("ChevronRight",ga);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const va=[["path",{d:"m18 15-6-6-6 6",key:"153udz"}]],Ru=h("ChevronUp",va);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const xa=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["line",{x1:"12",x2:"12",y1:"8",y2:"12",key:"1pkeuh"}],["line",{x1:"12",x2:"12.01",y1:"16",y2:"16",key:"4dfq90"}]],Au=h("CircleAlert",xa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ba=[["path",{d:"M21.801 10A10 10 0 1 1 17 3.335",key:"yps3ct"}],["path",{d:"m9 11 3 3L22 4",key:"1pflzl"}]],Tu=h("CircleCheckBig",ba);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const wa=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"m9 12 2 2 4-4",key:"dzmm74"}]],Pu=h("CircleCheck",wa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ka=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3",key:"1u773s"}],["path",{d:"M12 17h.01",key:"p32p05"}]],Ou=h("CircleHelp",ka);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ma=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"m15 9-6 6",key:"1uzhvr"}],["path",{d:"m9 9 6 6",key:"z0biqf"}]],Du=h("CircleX",Ma);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const _a=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}]],$u=h("Circle",_a);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ca=[["rect",{width:"8",height:"4",x:"8",y:"2",rx:"1",ry:"1",key:"tgr4d6"}],["path",{d:"M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2",key:"116196"}],["path",{d:"m9 14 2 2 4-4",key:"df797q"}]],Lu=h("ClipboardCheck",Ca);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ea=[["rect",{width:"8",height:"4",x:"8",y:"2",rx:"1",ry:"1",key:"tgr4d6"}],["path",{d:"M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2",key:"116196"}],["path",{d:"M12 11h4",key:"1jrz19"}],["path",{d:"M12 16h4",key:"n85exb"}],["path",{d:"M8 11h.01",key:"1dfujw"}],["path",{d:"M8 16h.01",key:"18s6g9"}]],Iu=h("ClipboardList",Ea);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Na=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["polyline",{points:"12 6 12 12 16 14",key:"68esgv"}]],ju=h("Clock",Na);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Sa=[["path",{d:"m18 16 4-4-4-4",key:"1inbqp"}],["path",{d:"m6 8-4 4 4 4",key:"15zrgr"}],["path",{d:"m14.5 4-5 16",key:"e7oirm"}]],zu=h("CodeXml",Sa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ra=[["polyline",{points:"16 18 22 12 16 6",key:"z7tu5w"}],["polyline",{points:"8 6 2 12 8 18",key:"1eg1df"}]],Fu=h("Code",Ra);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Aa=[["circle",{cx:"8",cy:"8",r:"6",key:"3yglwk"}],["path",{d:"M18.09 10.37A6 6 0 1 1 10.34 18",key:"t5s6rm"}],["path",{d:"M7 6h1v4",key:"1obek4"}],["path",{d:"m16.71 13.88.7.71-2.82 2.82",key:"1rbuyh"}]],Hu=h("Coins",Aa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ta=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M12 3v18",key:"108xh3"}]],Bu=h("Columns2",Ta);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Pa=[["path",{d:"m16.24 7.76-1.804 5.411a2 2 0 0 1-1.265 1.265L7.76 16.24l1.804-5.411a2 2 0 0 1 1.265-1.265z",key:"9ktpf1"}],["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}]],Vu=h("Compass",Pa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Oa=[["rect",{width:"14",height:"14",x:"8",y:"8",rx:"2",ry:"2",key:"17jyea"}],["path",{d:"M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2",key:"zix9uf"}]],Wu=h("Copy",Oa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Da=[["rect",{width:"16",height:"16",x:"4",y:"4",rx:"2",key:"14l7u7"}],["rect",{width:"6",height:"6",x:"9",y:"9",rx:"1",key:"5aljv4"}],["path",{d:"M15 2v2",key:"13l42r"}],["path",{d:"M15 20v2",key:"15mkzm"}],["path",{d:"M2 15h2",key:"1gxd5l"}],["path",{d:"M2 9h2",key:"1bbxkp"}],["path",{d:"M20 15h2",key:"19e6y8"}],["path",{d:"M20 9h2",key:"19tzq7"}],["path",{d:"M9 2v2",key:"165o2o"}],["path",{d:"M9 20v2",key:"i2bqo8"}]],qu=h("Cpu",Da);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const $a=[["ellipse",{cx:"12",cy:"5",rx:"9",ry:"3",key:"msslwz"}],["path",{d:"M3 5V19A9 3 0 0 0 21 19V5",key:"1wlel7"}],["path",{d:"M3 12A9 3 0 0 0 21 12",key:"mv7ke4"}]],Uu=h("Database",$a);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const La=[["path",{d:"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4",key:"ih7n3h"}],["polyline",{points:"7 10 12 15 17 10",key:"2ggqvy"}],["line",{x1:"12",x2:"12",y1:"15",y2:"3",key:"1vk2je"}]],Yu=h("Download",La);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ia=[["path",{d:"M21.54 15H17a2 2 0 0 0-2 2v4.54",key:"1djwo0"}],["path",{d:"M7 3.34V5a3 3 0 0 0 3 3a2 2 0 0 1 2 2c0 1.1.9 2 2 2a2 2 0 0 0 2-2c0-1.1.9-2 2-2h3.17",key:"1tzkfa"}],["path",{d:"M11 21.95V18a2 2 0 0 0-2-2a2 2 0 0 1-2-2v-1a2 2 0 0 0-2-2H2.05",key:"14pb5j"}],["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}]],Xu=h("Earth",Ia);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ja=[["circle",{cx:"12",cy:"12",r:"1",key:"41hilf"}],["circle",{cx:"19",cy:"12",r:"1",key:"1wjl8i"}],["circle",{cx:"5",cy:"12",r:"1",key:"1pcz8c"}]],Gu=h("Ellipsis",ja);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const za=[["path",{d:"M15 3h6v6",key:"1q9fwt"}],["path",{d:"M10 14 21 3",key:"gplh6r"}],["path",{d:"M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6",key:"a6xqqp"}]],Zu=h("ExternalLink",za);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Fa=[["path",{d:"M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49",key:"ct8e1f"}],["path",{d:"M14.084 14.158a3 3 0 0 1-4.242-4.242",key:"151rxh"}],["path",{d:"M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143",key:"13bj9a"}],["path",{d:"m2 2 20 20",key:"1ooewy"}]],Ku=h("EyeOff",Fa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ha=[["path",{d:"M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0",key:"1nclc0"}],["circle",{cx:"12",cy:"12",r:"3",key:"1v7zrd"}]],Qu=h("Eye",Ha);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ba=[["path",{d:"M4 22h14a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v4",key:"1pf5j1"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"m3 15 2 2 4-4",key:"1lhrkk"}]],Ju=h("FileCheck2",Ba);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Va=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M9 15h6",key:"cctwl0"}]],e1=h("FileMinus",Va);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Wa=[["path",{d:"m18 5-2.414-2.414A2 2 0 0 0 14.172 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2",key:"142zxg"}],["path",{d:"M21.378 12.626a1 1 0 0 0-3.004-3.004l-4.01 4.012a2 2 0 0 0-.506.854l-.837 2.87a.5.5 0 0 0 .62.62l2.87-.837a2 2 0 0 0 .854-.506z",key:"2t3380"}],["path",{d:"M8 18h1",key:"13wk12"}]],t1=h("FilePenLine",Wa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const qa=[["path",{d:"M12.5 22H18a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v9.5",key:"1couwa"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M13.378 15.626a1 1 0 1 0-3.004-3.004l-5.01 5.012a2 2 0 0 0-.506.854l-.837 2.87a.5.5 0 0 0 .62.62l2.87-.837a2 2 0 0 0 .854-.506z",key:"1y4qbx"}]],n1=h("FilePen",qa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ua=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M9 15h6",key:"cctwl0"}],["path",{d:"M12 18v-6",key:"17g6i2"}]],o1=h("FilePlus",Ua);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ya=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M8 13h2",key:"yr2amv"}],["path",{d:"M14 13h2",key:"un5t4a"}],["path",{d:"M8 17h2",key:"2yhykz"}],["path",{d:"M14 17h2",key:"10kma7"}]],r1=h("FileSpreadsheet",Ya);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Xa=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M10 9H8",key:"b1mrlr"}],["path",{d:"M16 13H8",key:"t4e002"}],["path",{d:"M16 17H8",key:"z1uh3a"}]],a1=h("FileText",Xa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ga=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}]],s1=h("File",Ga);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Za=[["path",{d:"M14 2v6a2 2 0 0 0 .245.96l5.51 10.08A2 2 0 0 1 18 22H6a2 2 0 0 1-1.755-2.96l5.51-10.08A2 2 0 0 0 10 8V2",key:"18mbvz"}],["path",{d:"M6.453 15h11.094",key:"3shlmq"}],["path",{d:"M8.5 2h7",key:"csnxdl"}]],i1=h("FlaskConical",Za);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ka=[["path",{d:"M9 20H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H20a2 2 0 0 1 2 2v5",key:"1w6njk"}],["circle",{cx:"13",cy:"12",r:"2",key:"1j92g6"}],["path",{d:"M18 19c-2.8 0-5-2.2-5-5v8",key:"pkpw2h"}],["circle",{cx:"20",cy:"19",r:"2",key:"1obnsp"}]],c1=h("FolderGit2",Ka);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Qa=[["path",{d:"m6 14 1.5-2.9A2 2 0 0 1 9.24 10H20a2 2 0 0 1 1.94 2.5l-1.54 6a2 2 0 0 1-1.95 1.5H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H18a2 2 0 0 1 2 2v2",key:"usdka0"}]],l1=h("FolderOpen",Qa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ja=[["path",{d:"M12 10v6",key:"1bos4e"}],["path",{d:"M9 13h6",key:"1uhe8q"}],["path",{d:"M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z",key:"1kt360"}]],d1=h("FolderPlus",Ja);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const es=[["path",{d:"M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z",key:"1kt360"}]],u1=h("Folder",es);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ts=[["path",{d:"m12 14 4-4",key:"9kzdfg"}],["path",{d:"M3.34 19a10 10 0 1 1 17.32 0",key:"19p75a"}]],f1=h("Gauge",ts);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ns=[["line",{x1:"6",x2:"6",y1:"3",y2:"15",key:"17qcm7"}],["circle",{cx:"18",cy:"6",r:"3",key:"1h7g24"}],["circle",{cx:"6",cy:"18",r:"3",key:"fqmcym"}],["path",{d:"M18 9a9 9 0 0 1-9 9",key:"n2h4wq"}]],h1=h("GitBranch",ns);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const os=[["circle",{cx:"18",cy:"18",r:"3",key:"1xkwt0"}],["circle",{cx:"6",cy:"6",r:"3",key:"1lh9wr"}],["path",{d:"M13 6h3a2 2 0 0 1 2 2v7",key:"1yeb86"}],["line",{x1:"6",x2:"6",y1:"9",y2:"21",key:"rroup"}]],p1=h("GitPullRequest",os);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const rs=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20",key:"13o1zl"}],["path",{d:"M2 12h20",key:"9i4pu4"}]],y1=h("Globe",rs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const as=[["path",{d:"M12 13V2l8 4-8 4",key:"5wlwwj"}],["path",{d:"M20.561 10.222a9 9 0 1 1-12.55-5.29",key:"1c0wjv"}],["path",{d:"M8.002 9.997a5 5 0 1 0 8.9 2.02",key:"gb1g7m"}]],m1=h("Goal",as);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ss=[["circle",{cx:"9",cy:"12",r:"1",key:"1vctgf"}],["circle",{cx:"9",cy:"5",r:"1",key:"hp0tcf"}],["circle",{cx:"9",cy:"19",r:"1",key:"fkjjf6"}],["circle",{cx:"15",cy:"12",r:"1",key:"1tmaij"}],["circle",{cx:"15",cy:"5",r:"1",key:"19l28e"}],["circle",{cx:"15",cy:"19",r:"1",key:"f4zoj3"}]],g1=h("GripVertical",ss);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const is=[["path",{d:"M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8",key:"1357e3"}],["path",{d:"M3 3v5h5",key:"1xhq8a"}],["path",{d:"M12 7v5l4 2",key:"1fdv2h"}]],v1=h("History",is);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const cs=[["path",{d:"M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8",key:"5wwlr5"}],["path",{d:"M3 10a2 2 0 0 1 .709-1.528l7-5.999a2 2 0 0 1 2.582 0l7 5.999A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z",key:"1d0kgt"}]],x1=h("House",cs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ls=[["path",{d:"M10.3 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v10l-3.1-3.1a2 2 0 0 0-2.814.014L6 21",key:"9csbqa"}],["path",{d:"m14 19 3 3v-5.5",key:"9ldu5r"}],["path",{d:"m17 22 3-3",key:"1nkfve"}],["circle",{cx:"9",cy:"9",r:"2",key:"af1f0g"}]],b1=h("ImageDown",ls);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ds=[["path",{d:"M16 5h6",key:"1vod17"}],["path",{d:"M19 2v6",key:"4bpg5p"}],["path",{d:"M21 11.5V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h7.5",key:"1ue2ih"}],["path",{d:"m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21",key:"1xmnt7"}],["circle",{cx:"9",cy:"9",r:"2",key:"af1f0g"}]],w1=h("ImagePlus",ds);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const us=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",ry:"2",key:"1m3agn"}],["circle",{cx:"9",cy:"9",r:"2",key:"af1f0g"}],["path",{d:"m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21",key:"1xmnt7"}]],k1=h("Image",us);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const fs=[["polyline",{points:"22 12 16 12 14 15 10 15 8 12 2 12",key:"o97t9d"}],["path",{d:"M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z",key:"oot6mr"}]],M1=h("Inbox",fs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const hs=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"M12 16v-4",key:"1dtifu"}],["path",{d:"M12 8h.01",key:"e9boi3"}]],_1=h("Info",hs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ps=[["line",{x1:"19",x2:"10",y1:"4",y2:"4",key:"15jd3p"}],["line",{x1:"14",x2:"5",y1:"20",y2:"20",key:"bu0au3"}],["line",{x1:"15",x2:"9",y1:"4",y2:"20",key:"uljnxc"}]],C1=h("Italic",ps);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ys=[["path",{d:"M12.83 2.18a2 2 0 0 0-1.66 0L2.6 6.08a1 1 0 0 0 0 1.83l8.58 3.91a2 2 0 0 0 1.66 0l8.58-3.9a1 1 0 0 0 0-1.83z",key:"zw3jo"}],["path",{d:"M2 12a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 12",key:"1wduqc"}],["path",{d:"M2 17a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 17",key:"kqbvx6"}]],E1=h("Layers",ys);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ms=[["rect",{width:"7",height:"18",x:"3",y:"3",rx:"1",key:"2obqm"}],["rect",{width:"7",height:"7",x:"14",y:"3",rx:"1",key:"6d4xhi"}],["rect",{width:"7",height:"7",x:"14",y:"14",rx:"1",key:"nxv5o0"}]],N1=h("LayoutPanelLeft",ms);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const gs=[["rect",{width:"18",height:"7",x:"3",y:"3",rx:"1",key:"f1a2em"}],["rect",{width:"7",height:"7",x:"3",y:"14",rx:"1",key:"1bb6yr"}],["rect",{width:"7",height:"7",x:"14",y:"14",rx:"1",key:"nxv5o0"}]],S1=h("LayoutPanelTop",gs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const vs=[["path",{d:"m16 6 4 14",key:"ji33uf"}],["path",{d:"M12 6v14",key:"1n7gus"}],["path",{d:"M8 8v12",key:"1gg7y9"}],["path",{d:"M4 4v16",key:"6qkkli"}]],R1=h("Library",vs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const xs=[["path",{d:"M15 14c.2-1 .7-1.7 1.5-2.5 1-.9 1.5-2.2 1.5-3.5A6 6 0 0 0 6 8c0 1 .2 2.2 1.5 3.5.7.7 1.3 1.5 1.5 2.5",key:"1gvzjb"}],["path",{d:"M9 18h6",key:"x1upvd"}],["path",{d:"M10 22h4",key:"ceow96"}]],A1=h("Lightbulb",xs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const bs=[["path",{d:"M9 17H7A5 5 0 0 1 7 7h2",key:"8i5ue5"}],["path",{d:"M15 7h2a5 5 0 1 1 0 10h-2",key:"1b9ql8"}],["line",{x1:"8",x2:"16",y1:"12",y2:"12",key:"1jonct"}]],T1=h("Link2",bs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ws=[["path",{d:"m3 17 2 2 4-4",key:"1jhpwq"}],["path",{d:"m3 7 2 2 4-4",key:"1obspn"}],["path",{d:"M13 6h8",key:"15sg57"}],["path",{d:"M13 12h8",key:"h98zly"}],["path",{d:"M13 18h8",key:"oe0vm4"}]],P1=h("ListChecks",ws);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ks=[["rect",{x:"3",y:"5",width:"6",height:"6",rx:"1",key:"1defrl"}],["path",{d:"m3 17 2 2 4-4",key:"1jhpwq"}],["path",{d:"M13 6h8",key:"15sg57"}],["path",{d:"M13 12h8",key:"h98zly"}],["path",{d:"M13 18h8",key:"oe0vm4"}]],O1=h("ListTodo",ks);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ms=[["path",{d:"M3 12h.01",key:"nlz23k"}],["path",{d:"M3 18h.01",key:"1tta3j"}],["path",{d:"M3 6h.01",key:"1rqtza"}],["path",{d:"M8 12h13",key:"1za7za"}],["path",{d:"M8 18h13",key:"1lx6n3"}],["path",{d:"M8 6h13",key:"ik3vkj"}]],D1=h("List",Ms);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const _s=[["path",{d:"M21 12a9 9 0 1 1-6.219-8.56",key:"13zald"}]],$1=h("LoaderCircle",_s);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Cs=[["rect",{width:"18",height:"11",x:"3",y:"11",rx:"2",ry:"2",key:"1w4ew1"}],["path",{d:"M7 11V7a5 5 0 0 1 10 0v4",key:"fwvmzm"}]],L1=h("Lock",Cs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Es=[["path",{d:"M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4",key:"1uf3rs"}],["polyline",{points:"16 17 21 12 16 7",key:"1gabdz"}],["line",{x1:"21",x2:"9",y1:"12",y2:"12",key:"1uyos4"}]],I1=h("LogOut",Es);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ns=[["rect",{width:"20",height:"16",x:"2",y:"4",rx:"2",key:"18n3k1"}],["path",{d:"m22 7-8.97 5.7a1.94 1.94 0 0 1-2.06 0L2 7",key:"1ocrg3"}]],j1=h("Mail",Ns);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ss=[["path",{d:"M20 10c0 4.993-5.539 10.193-7.399 11.799a1 1 0 0 1-1.202 0C9.539 20.193 4 14.993 4 10a8 8 0 0 1 16 0",key:"1r0f0z"}],["circle",{cx:"12",cy:"10",r:"3",key:"ilqhr7"}]],z1=h("MapPin",Ss);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Rs=[["polyline",{points:"15 3 21 3 21 9",key:"mznyad"}],["polyline",{points:"9 21 3 21 3 15",key:"1avn1i"}],["line",{x1:"21",x2:"14",y1:"3",y2:"10",key:"ota7mn"}],["line",{x1:"3",x2:"10",y1:"21",y2:"14",key:"1atl0r"}]],F1=h("Maximize2",Rs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const As=[["line",{x1:"4",x2:"20",y1:"12",y2:"12",key:"1e0a9i"}],["line",{x1:"4",x2:"20",y1:"6",y2:"6",key:"1owob3"}],["line",{x1:"4",x2:"20",y1:"18",y2:"18",key:"yk5zj1"}]],H1=h("Menu",As);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ts=[["path",{d:"M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z",key:"1lielz"}]],B1=h("MessageSquare",Ts);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ps=[["line",{x1:"2",x2:"22",y1:"2",y2:"22",key:"a6p6uj"}],["path",{d:"M18.89 13.23A7.12 7.12 0 0 0 19 12v-2",key:"80xlxr"}],["path",{d:"M5 10v2a7 7 0 0 0 12 5",key:"p2k8kg"}],["path",{d:"M15 9.34V5a3 3 0 0 0-5.68-1.33",key:"1gzdoj"}],["path",{d:"M9 9v3a3 3 0 0 0 5.12 2.12",key:"r2i35w"}],["line",{x1:"12",x2:"12",y1:"19",y2:"22",key:"x3vr5v"}]],V1=h("MicOff",Ps);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Os=[["path",{d:"M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z",key:"131961"}],["path",{d:"M19 10v2a7 7 0 0 1-14 0v-2",key:"1vc78b"}],["line",{x1:"12",x2:"12",y1:"19",y2:"22",key:"x3vr5v"}]],W1=h("Mic",Os);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ds=[["polyline",{points:"4 14 10 14 10 20",key:"11kfnr"}],["polyline",{points:"20 10 14 10 14 4",key:"rlmsce"}],["line",{x1:"14",x2:"21",y1:"10",y2:"3",key:"o5lafz"}],["line",{x1:"3",x2:"10",y1:"21",y2:"14",key:"1atl0r"}]],q1=h("Minimize2",Ds);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const $s=[["path",{d:"M5 12h14",key:"1ays0h"}]],U1=h("Minus",$s);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ls=[["path",{d:"M18 8V6a2 2 0 0 0-2-2H4a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h8",key:"10dyio"}],["path",{d:"M10 19v-3.96 3.15",key:"1irgej"}],["path",{d:"M7 19h5",key:"qswx4l"}],["rect",{width:"6",height:"10",x:"16",y:"12",rx:"2",key:"1egngj"}]],Y1=h("MonitorSmartphone",Ls);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Is=[["rect",{width:"20",height:"14",x:"2",y:"3",rx:"2",key:"48i651"}],["line",{x1:"8",x2:"16",y1:"21",y2:"21",key:"1svkeh"}],["line",{x1:"12",x2:"12",y1:"17",y2:"21",key:"vw1qmm"}]],X1=h("Monitor",Is);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const js=[["path",{d:"M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z",key:"a7tn18"}]],G1=h("Moon",js);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const zs=[["path",{d:"M12 22v-9",key:"x3hkom"}],["path",{d:"M15.17 2.21a1.67 1.67 0 0 1 1.63 0L21 4.57a1.93 1.93 0 0 1 0 3.36L8.82 14.79a1.655 1.655 0 0 1-1.64 0L3 12.43a1.93 1.93 0 0 1 0-3.36z",key:"2ntwy6"}],["path",{d:"M20 13v3.87a2.06 2.06 0 0 1-1.11 1.83l-6 3.08a1.93 1.93 0 0 1-1.78 0l-6-3.08A2.06 2.06 0 0 1 4 16.87V13",key:"1pmm1c"}],["path",{d:"M21 12.43a1.93 1.93 0 0 0 0-3.36L8.83 2.2a1.64 1.64 0 0 0-1.63 0L3 4.57a1.93 1.93 0 0 0 0 3.36l12.18 6.86a1.636 1.636 0 0 0 1.63 0z",key:"12ttoo"}]],Z1=h("PackageOpen",zs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Fs=[["path",{d:"M11 21.73a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73z",key:"1a0edw"}],["path",{d:"M12 22V12",key:"d0xqtd"}],["polyline",{points:"3.29 7 12 12 20.71 7",key:"ousv84"}],["path",{d:"m7.5 4.27 9 5.15",key:"1c824w"}]],K1=h("Package",Fs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Hs=[["circle",{cx:"13.5",cy:"6.5",r:".5",fill:"currentColor",key:"1okk4w"}],["circle",{cx:"17.5",cy:"10.5",r:".5",fill:"currentColor",key:"f64h9f"}],["circle",{cx:"8.5",cy:"7.5",r:".5",fill:"currentColor",key:"fotxhn"}],["circle",{cx:"6.5",cy:"12.5",r:".5",fill:"currentColor",key:"qy21gx"}],["path",{d:"M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2z",key:"12rzf8"}]],Q1=h("Palette",Hs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Bs=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M15 3v18",key:"14nvp0"}],["path",{d:"m8 9 3 3-3 3",key:"12hl5m"}]],J1=h("PanelRightClose",Bs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Vs=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M15 3v18",key:"14nvp0"}],["path",{d:"m10 15-3-3 3-3",key:"1pgupc"}]],ef=h("PanelRightOpen",Vs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ws=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M3 9h18",key:"1pudct"}]],tf=h("PanelTop",Ws);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const qs=[["path",{d:"M13.234 20.252 21 12.3",key:"1cbrk9"}],["path",{d:"m16 6-8.414 8.586a2 2 0 0 0 0 2.828 2 2 0 0 0 2.828 0l8.414-8.586a4 4 0 0 0 0-5.656 4 4 0 0 0-5.656 0l-8.415 8.585a6 6 0 1 0 8.486 8.486",key:"1pkts6"}]],nf=h("Paperclip",qs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Us=[["rect",{x:"14",y:"4",width:"4",height:"16",rx:"1",key:"zuxfzm"}],["rect",{x:"6",y:"4",width:"4",height:"16",rx:"1",key:"1okwgv"}]],of=h("Pause",Us);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ys=[["path",{d:"M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z",key:"1a8usu"}],["path",{d:"m15 5 4 4",key:"1mk7zo"}]],rf=h("Pencil",Ys);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Xs=[["path",{d:"M12 17v5",key:"bb1du9"}],["path",{d:"M15 9.34V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H7.89",key:"znwnzq"}],["path",{d:"m2 2 20 20",key:"1ooewy"}],["path",{d:"M9 9v1.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h11",key:"c9qhm2"}]],af=h("PinOff",Xs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Gs=[["path",{d:"M12 17v5",key:"bb1du9"}],["path",{d:"M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z",key:"1nkz8b"}]],sf=h("Pin",Gs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Zs=[["polygon",{points:"6 3 20 12 6 21 6 3",key:"1oa8hb"}]],cf=h("Play",Zs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ks=[["path",{d:"M12 22v-5",key:"1ega77"}],["path",{d:"M9 8V2",key:"14iosj"}],["path",{d:"M15 8V2",key:"18g5xt"}],["path",{d:"M18 8v5a4 4 0 0 1-4 4h-4a4 4 0 0 1-4-4V8Z",key:"osxo6l"}]],lf=h("Plug",Ks);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Qs=[["path",{d:"M5 12h14",key:"1ays0h"}],["path",{d:"M12 5v14",key:"s699le"}]],df=h("Plus",Qs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Js=[["path",{d:"M2 3h20",key:"91anmk"}],["path",{d:"M21 3v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V3",key:"2k9sn8"}],["path",{d:"m7 21 5-5 5 5",key:"bip4we"}]],uf=h("Presentation",Js);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ei=[["rect",{width:"5",height:"5",x:"3",y:"3",rx:"1",key:"1tu5fj"}],["rect",{width:"5",height:"5",x:"16",y:"3",rx:"1",key:"1v8r4q"}],["rect",{width:"5",height:"5",x:"3",y:"16",rx:"1",key:"1x03jg"}],["path",{d:"M21 16h-3a2 2 0 0 0-2 2v3",key:"177gqh"}],["path",{d:"M21 21v.01",key:"ents32"}],["path",{d:"M12 7v3a2 2 0 0 1-2 2H7",key:"8crl2c"}],["path",{d:"M3 12h.01",key:"nlz23k"}],["path",{d:"M12 3h.01",key:"n36tog"}],["path",{d:"M12 16v.01",key:"133mhm"}],["path",{d:"M16 12h1",key:"1slzba"}],["path",{d:"M21 12v.01",key:"1lwtk9"}],["path",{d:"M12 21v-1",key:"1880an"}]],ff=h("QrCode",ei);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ti=[["path",{d:"M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8",key:"v9h5vc"}],["path",{d:"M21 3v5h-5",key:"1q7to0"}],["path",{d:"M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16",key:"3uifl3"}],["path",{d:"M8 16H3v5",key:"1cv678"}]],hf=h("RefreshCw",ti);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ni=[["path",{d:"M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8",key:"1357e3"}],["path",{d:"M3 3v5h5",key:"1xhq8a"}]],pf=h("RotateCcw",ni);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const oi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M21 9H3",key:"1338ky"}],["path",{d:"M21 15H3",key:"9uk58r"}]],yf=h("Rows3",oi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ri=[["path",{d:"M15.2 3a2 2 0 0 1 1.4.6l3.8 3.8a2 2 0 0 1 .6 1.4V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z",key:"1c8476"}],["path",{d:"M17 21v-7a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v7",key:"1ydtos"}],["path",{d:"M7 3v4a1 1 0 0 0 1 1h7",key:"t51u73"}]],mf=h("Save",ri);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ai=[["circle",{cx:"11",cy:"11",r:"8",key:"4ej97u"}],["path",{d:"m21 21-4.3-4.3",key:"1qie3q"}]],gf=h("Search",ai);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const si=[["path",{d:"M14.536 21.686a.5.5 0 0 0 .937-.024l6.5-19a.496.496 0 0 0-.635-.635l-19 6.5a.5.5 0 0 0-.024.937l7.93 3.18a2 2 0 0 1 1.112 1.11z",key:"1ffxy3"}],["path",{d:"m21.854 2.147-10.94 10.939",key:"12cjpa"}]],vf=h("Send",si);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ii=[["path",{d:"M20 7h-9",key:"3s1dr2"}],["path",{d:"M14 17H5",key:"gfn3mx"}],["circle",{cx:"17",cy:"17",r:"3",key:"18b49y"}],["circle",{cx:"7",cy:"7",r:"3",key:"dfmy0x"}]],xf=h("Settings2",ii);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ci=[["path",{d:"M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z",key:"1qme2f"}],["circle",{cx:"12",cy:"12",r:"3",key:"1v7zrd"}]],bf=h("Settings",ci);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const li=[["path",{d:"M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z",key:"oel41y"}],["path",{d:"M12 8v4",key:"1got3b"}],["path",{d:"M12 16h.01",key:"1drbdi"}]],wf=h("ShieldAlert",li);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const di=[["path",{d:"M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z",key:"oel41y"}],["path",{d:"m9 12 2 2 4-4",key:"dzmm74"}]],kf=h("ShieldCheck",di);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ui=[["line",{x1:"21",x2:"14",y1:"4",y2:"4",key:"obuewd"}],["line",{x1:"10",x2:"3",y1:"4",y2:"4",key:"1q6298"}],["line",{x1:"21",x2:"12",y1:"12",y2:"12",key:"1iu8h1"}],["line",{x1:"8",x2:"3",y1:"12",y2:"12",key:"ntss68"}],["line",{x1:"21",x2:"16",y1:"20",y2:"20",key:"14d8ph"}],["line",{x1:"12",x2:"3",y1:"20",y2:"20",key:"m0wm8r"}],["line",{x1:"14",x2:"14",y1:"2",y2:"6",key:"14e1ph"}],["line",{x1:"8",x2:"8",y1:"10",y2:"14",key:"1i6ji0"}],["line",{x1:"16",x2:"16",y1:"18",y2:"22",key:"1lctlv"}]],Mf=h("SlidersHorizontal",ui);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const fi=[["rect",{width:"14",height:"20",x:"5",y:"2",rx:"2",ry:"2",key:"1yt0o3"}],["path",{d:"M12 18h.01",key:"mhygvu"}]],_f=h("Smartphone",fi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const hi=[["path",{d:"M9.937 15.5A2 2 0 0 0 8.5 14.063l-6.135-1.582a.5.5 0 0 1 0-.962L8.5 9.936A2 2 0 0 0 9.937 8.5l1.582-6.135a.5.5 0 0 1 .963 0L14.063 8.5A2 2 0 0 0 15.5 9.937l6.135 1.581a.5.5 0 0 1 0 .964L15.5 14.063a2 2 0 0 0-1.437 1.437l-1.582 6.135a.5.5 0 0 1-.963 0z",key:"4pj2yx"}],["path",{d:"M20 3v4",key:"1olli1"}],["path",{d:"M22 5h-4",key:"1gvqau"}],["path",{d:"M4 17v2",key:"vumght"}],["path",{d:"M5 18H3",key:"zchphs"}]],Cf=h("Sparkles",hi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const pi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",ry:"2",key:"1m3agn"}],["path",{d:"M9 17c2 0 2.8-1 2.8-2.8V10c0-2 1-3.3 3.2-3",key:"m1af9g"}],["path",{d:"M9 11.2h5.7",key:"3zgcl2"}]],Ef=h("SquareFunction",pi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const yi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}]],Nf=h("Square",yi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const mi=[["path",{d:"M8.34 8.34 2 9.27l5 4.87L5.82 21 12 17.77 18.18 21l-.59-3.43",key:"16m0ql"}],["path",{d:"M18.42 12.76 22 9.27l-6.91-1L12 2l-1.44 2.91",key:"1vt8nq"}],["line",{x1:"2",x2:"22",y1:"2",y2:"22",key:"a6p6uj"}]],Sf=h("StarOff",mi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const gi=[["path",{d:"M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z",key:"r04s7s"}]],Rf=h("Star",gi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const vi=[["circle",{cx:"12",cy:"12",r:"4",key:"4exip2"}],["path",{d:"M12 2v2",key:"tus03m"}],["path",{d:"M12 20v2",key:"1lh1kg"}],["path",{d:"m4.93 4.93 1.41 1.41",key:"149t6j"}],["path",{d:"m17.66 17.66 1.41 1.41",key:"ptbguv"}],["path",{d:"M2 12h2",key:"1t8f8n"}],["path",{d:"M20 12h2",key:"1q8mjw"}],["path",{d:"m6.34 17.66-1.41 1.41",key:"1m8zz5"}],["path",{d:"m19.07 4.93-1.41 1.41",key:"1shlcs"}]],Af=h("Sun",vi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const xi=[["path",{d:"M12 21v-6",key:"lihzve"}],["path",{d:"M12 9V3",key:"da5inc"}],["path",{d:"M3 15h18",key:"5xshup"}],["path",{d:"M3 9h18",key:"1pudct"}],["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}]],Tf=h("TableCellsMerge",xi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const bi=[["path",{d:"M12 15V9",key:"8c7uyn"}],["path",{d:"M3 15h18",key:"5xshup"}],["path",{d:"M3 9h18",key:"1pudct"}],["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}]],Pf=h("TableCellsSplit",bi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const wi=[["rect",{width:"10",height:"14",x:"3",y:"8",rx:"2",key:"1vrsiq"}],["path",{d:"M5 4a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2h-2.4",key:"1j4zmg"}],["path",{d:"M8 18h.01",key:"lrp35t"}]],Of=h("TabletSmartphone",wi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ki=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["circle",{cx:"12",cy:"12",r:"6",key:"1vlfrh"}],["circle",{cx:"12",cy:"12",r:"2",key:"1c9p78"}]],Df=h("Target",ki);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Mi=[["polyline",{points:"4 17 10 11 4 5",key:"akl6gq"}],["line",{x1:"12",x2:"20",y1:"19",y2:"19",key:"q2wloq"}]],$f=h("Terminal",Mi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const _i=[["rect",{width:"20",height:"12",x:"2",y:"6",rx:"6",ry:"6",key:"f2vt7d"}],["circle",{cx:"8",cy:"12",r:"2",key:"1nvbw3"}]],Lf=h("ToggleLeft",_i);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ci=[["rect",{width:"20",height:"12",x:"2",y:"6",rx:"6",ry:"6",key:"f2vt7d"}],["circle",{cx:"16",cy:"12",r:"2",key:"4ma0v8"}]],If=h("ToggleRight",Ci);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ei=[["path",{d:"M3 6h18",key:"d0wm0j"}],["path",{d:"M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6",key:"4alrt4"}],["path",{d:"M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2",key:"v07s0e"}],["line",{x1:"10",x2:"10",y1:"11",y2:"17",key:"1uufr5"}],["line",{x1:"14",x2:"14",y1:"11",y2:"17",key:"xtxkd"}]],jf=h("Trash2",Ei);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ni=[["polyline",{points:"22 17 13.5 8.5 8.5 13.5 2 7",key:"1r2t7k"}],["polyline",{points:"16 17 22 17 22 11",key:"11uiuu"}]],zf=h("TrendingDown",Ni);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Si=[["polyline",{points:"22 7 13.5 15.5 8.5 10.5 2 17",key:"126l90"}],["polyline",{points:"16 7 22 7 22 13",key:"kwv8wd"}]],Ff=h("TrendingUp",Si);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ri=[["path",{d:"m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3",key:"wmoenq"}],["path",{d:"M12 9v4",key:"juzpu7"}],["path",{d:"M12 17h.01",key:"p32p05"}]],Hf=h("TriangleAlert",Ri);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ai=[["polyline",{points:"4 7 4 4 20 4 20 7",key:"1nosan"}],["line",{x1:"9",x2:"15",y1:"20",y2:"20",key:"swin9y"}],["line",{x1:"12",x2:"12",y1:"4",y2:"20",key:"1tx1rr"}]],Bf=h("Type",Ai);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ti=[["path",{d:"M6 4v6a6 6 0 0 0 12 0V4",key:"9kb039"}],["line",{x1:"4",x2:"20",y1:"20",y2:"20",key:"nun2al"}]],Vf=h("Underline",Ti);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Pi=[["path",{d:"M9 14 4 9l5-5",key:"102s5s"}],["path",{d:"M4 9h10.5a5.5 5.5 0 0 1 5.5 5.5a5.5 5.5 0 0 1-5.5 5.5H11",key:"f3b9sd"}]],Wf=h("Undo2",Pi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Oi=[["path",{d:"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4",key:"ih7n3h"}],["polyline",{points:"17 8 12 3 7 8",key:"t8dd8p"}],["line",{x1:"12",x2:"12",y1:"3",y2:"15",key:"widbto"}]],qf=h("Upload",Oi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Di=[["path",{d:"M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2",key:"975kel"}],["circle",{cx:"12",cy:"7",r:"4",key:"17ys0d"}]],Uf=h("User",Di);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const $i=[["path",{d:"M18 21a8 8 0 0 0-16 0",key:"3ypg7q"}],["circle",{cx:"10",cy:"8",r:"5",key:"o932ke"}],["path",{d:"M22 20c0-3.37-2-6.5-4-8a5 5 0 0 0-.45-8.3",key:"10s06x"}]],Yf=h("UsersRound",$i);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Li=[["path",{d:"M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2",key:"1yyitq"}],["circle",{cx:"9",cy:"7",r:"4",key:"nufk8"}],["path",{d:"M22 21v-2a4 4 0 0 0-3-3.87",key:"kshegd"}],["path",{d:"M16 3.13a4 4 0 0 1 0 7.75",key:"1da9ce"}]],Xf=h("Users",Li);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ii=[["path",{d:"m21.64 3.64-1.28-1.28a1.21 1.21 0 0 0-1.72 0L2.36 18.64a1.21 1.21 0 0 0 0 1.72l1.28 1.28a1.2 1.2 0 0 0 1.72 0L21.64 5.36a1.2 1.2 0 0 0 0-1.72",key:"ul74o6"}],["path",{d:"m14 7 3 3",key:"1r5n42"}],["path",{d:"M5 6v4",key:"ilb8ba"}],["path",{d:"M19 14v4",key:"blhpug"}],["path",{d:"M10 2v2",key:"7u0qdc"}],["path",{d:"M7 8H3",key:"zfb6yr"}],["path",{d:"M21 16h-4",key:"1cnmox"}],["path",{d:"M11 3H9",key:"1obp7u"}]],Gf=h("WandSparkles",Ii);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ji=[["path",{d:"M12 20h.01",key:"zekei9"}],["path",{d:"M2 8.82a15 15 0 0 1 20 0",key:"dnpr2z"}],["path",{d:"M5 12.859a10 10 0 0 1 14 0",key:"1x1e6c"}],["path",{d:"M8.5 16.429a5 5 0 0 1 7 0",key:"1bycff"}]],Zf=h("Wifi",ji);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const zi=[["path",{d:"M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z",key:"cbrjhi"}]],Kf=h("Wrench",zi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Fi=[["path",{d:"M18 6 6 18",key:"1bl5f8"}],["path",{d:"m6 6 12 12",key:"d8bk6v"}]],Qf=h("X",Fi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Hi=[["path",{d:"M4 14a1 1 0 0 1-.78-1.63l9.9-10.2a.5.5 0 0 1 .86.46l-1.92 6.02A1 1 0 0 0 13 10h7a1 1 0 0 1 .78 1.63l-9.9 10.2a.5.5 0 0 1-.86-.46l1.92-6.02A1 1 0 0 0 11 14z",key:"1xq2db"}]],Jf=h("Zap",Hi);function Q(e,t,{checkForDefaultPrevented:n=!0}={}){return function(r){if(e==null||e(r),n===!1||!r.defaultPrevented)return t==null?void 0:t(r)}}function _n(e,t){if(typeof e=="function")return e(t);e!=null&&(e.current=t)}function Qn(...e){return t=>{let n=!1;const o=e.map(r=>{const a=_n(r,t);return!n&&typeof a=="function"&&(n=!0),a});if(n)return()=>{for(let r=0;r<o.length;r++){const a=o[r];typeof a=="function"?a():_n(e[r],null)}}}}function de(...e){return d.useCallback(Qn(...e),e)}function Bi(e,t){const n=d.createContext(t),o=a=>{const{children:i,...c}=a,u=d.useMemo(()=>c,Object.values(c));return _.jsx(n.Provider,{value:u,children:i})};o.displayName=e+"Provider";function r(a){const i=d.useContext(n);if(i)return i;if(t!==void 0)return t;throw new Error(`\`${a}\` must be used within \`${e}\``)}return[o,r]}function Qt(e,t=[]){let n=[];function o(a,i){const c=d.createContext(i),u=n.length;n=[...n,i];const l=s=>{var g;const{scope:p,children:y,...v}=s,m=((g=p==null?void 0:p[e])==null?void 0:g[u])||c,x=d.useMemo(()=>v,Object.values(v));return _.jsx(m.Provider,{value:x,children:y})};l.displayName=a+"Provider";function f(s,p){var m;const y=((m=p==null?void 0:p[e])==null?void 0:m[u])||c,v=d.useContext(y);if(v)return v;if(i!==void 0)return i;throw new Error(`\`${s}\` must be used within \`${a}\``)}return[l,f]}const r=()=>{const a=n.map(i=>d.createContext(i));return function(c){const u=(c==null?void 0:c[e])||a;return d.useMemo(()=>({[`__scope${e}`]:{...c,[e]:u}}),[c,u])}};return r.scopeName=e,[o,Vi(r,...t)]}function Vi(...e){const t=e[0];if(e.length===1)return t;const n=()=>{const o=e.map(r=>({useScope:r(),scopeName:r.scopeName}));return function(a){const i=o.reduce((c,{useScope:u,scopeName:l})=>{const s=u(a)[`__scope${l}`];return{...c,...s}},{});return d.useMemo(()=>({[`__scope${t.scopeName}`]:i}),[i])}};return n.scopeName=t.scopeName,n}var Ce=globalThis!=null&&globalThis.document?d.useLayoutEffect:()=>{},Wi=Gn[" useId ".trim().toString()]||(()=>{}),qi=0;function pt(e){const[t,n]=d.useState(Wi());return Ce(()=>{n(o=>o??String(qi++))},[e]),e||(t?`radix-${t}`:"")}var Ui=Gn[" useInsertionEffect ".trim().toString()]||Ce;function Jn({prop:e,defaultProp:t,onChange:n=()=>{},caller:o}){const[r,a,i]=Yi({defaultProp:t,onChange:n}),c=e!==void 0,u=c?e:r;{const f=d.useRef(e!==void 0);d.useEffect(()=>{const s=f.current;s!==c&&console.warn(`${o} is changing from ${s?"controlled":"uncontrolled"} to ${c?"controlled":"uncontrolled"}. Components should not switch from controlled to uncontrolled (or vice versa). Decide between using a controlled or uncontrolled value for the lifetime of the component.`),f.current=c},[c,o])}const l=d.useCallback(f=>{var s;if(c){const p=Xi(f)?f(e):f;p!==e&&((s=i.current)==null||s.call(i,p))}else a(f)},[c,e,a,i]);return[u,l]}function Yi({defaultProp:e,onChange:t}){const[n,o]=d.useState(e),r=d.useRef(n),a=d.useRef(t);return Ui(()=>{a.current=t},[t]),d.useEffect(()=>{var i;r.current!==n&&((i=a.current)==null||i.call(a,n),r.current=n)},[n,r]),[n,o,a]}function Xi(e){return typeof e=="function"}function eo(e){const t=Gi(e),n=d.forwardRef((o,r)=>{const{children:a,...i}=o,c=d.Children.toArray(a),u=c.find(Ki);if(u){const l=u.props.children,f=c.map(s=>s===u?d.Children.count(l)>1?d.Children.only(null):d.isValidElement(l)?l.props.children:null:s);return _.jsx(t,{...i,ref:r,children:d.isValidElement(l)?d.cloneElement(l,void 0,f):null})}return _.jsx(t,{...i,ref:r,children:a})});return n.displayName=`${e}.Slot`,n}function Gi(e){const t=d.forwardRef((n,o)=>{const{children:r,...a}=n;if(d.isValidElement(r)){const i=Ji(r),c=Qi(a,r.props);return r.type!==d.Fragment&&(c.ref=o?Qn(o,i):i),d.cloneElement(r,c)}return d.Children.count(r)>1?d.Children.only(null):null});return t.displayName=`${e}.SlotClone`,t}var to=Symbol("radix.slottable");function Zi(e){const t=({children:n})=>_.jsx(_.Fragment,{children:n});return t.displayName=`${e}.Slottable`,t.__radixId=to,t}function Ki(e){return d.isValidElement(e)&&typeof e.type=="function"&&"__radixId"in e.type&&e.type.__radixId===to}function Qi(e,t){const n={...t};for(const o in t){const r=e[o],a=t[o];/^on[A-Z]/.test(o)?r&&a?n[o]=(...c)=>{const u=a(...c);return r(...c),u}:r&&(n[o]=r):o==="style"?n[o]={...r,...a}:o==="className"&&(n[o]=[r,a].filter(Boolean).join(" "))}return{...e,...n}}function Ji(e){var o,r;let t=(o=Object.getOwnPropertyDescriptor(e.props,"ref"))==null?void 0:o.get,n=t&&"isReactWarning"in t&&t.isReactWarning;return n?e.ref:(t=(r=Object.getOwnPropertyDescriptor(e,"ref"))==null?void 0:r.get,n=t&&"isReactWarning"in t&&t.isReactWarning,n?e.props.ref:e.props.ref||e.ref)}var ec=["a","button","div","form","h2","h3","img","input","label","li","nav","ol","p","select","span","svg","ul"],J=ec.reduce((e,t)=>{const n=eo(`Primitive.${t}`),o=d.forwardRef((r,a)=>{const{asChild:i,...c}=r,u=i?n:t;return typeof window<"u"&&(window[Symbol.for("radix-ui")]=!0),_.jsx(u,{...c,ref:a})});return o.displayName=`Primitive.${t}`,{...e,[t]:o}},{});function tc(e,t){e&&Zn.flushSync(()=>e.dispatchEvent(t))}function Ue(e){const t=d.useRef(e);return d.useEffect(()=>{t.current=e}),d.useMemo(()=>(...n)=>{var o;return(o=t.current)==null?void 0:o.call(t,...n)},[])}function nc(e,t=globalThis==null?void 0:globalThis.document){const n=Ue(e);d.useEffect(()=>{const o=r=>{r.key==="Escape"&&n(r)};return t.addEventListener("keydown",o,{capture:!0}),()=>t.removeEventListener("keydown",o,{capture:!0})},[n,t])}var oc="DismissableLayer",qt="dismissableLayer.update",rc="dismissableLayer.pointerDownOutside",ac="dismissableLayer.focusOutside",Cn,no=d.createContext({layers:new Set,layersWithOutsidePointerEventsDisabled:new Set,branches:new Set}),Jt=d.forwardRef((e,t)=>{const{disableOutsidePointerEvents:n=!1,onEscapeKeyDown:o,onPointerDownOutside:r,onFocusOutside:a,onInteractOutside:i,onDismiss:c,...u}=e,l=d.useContext(no),[f,s]=d.useState(null),p=(f==null?void 0:f.ownerDocument)??(globalThis==null?void 0:globalThis.document),[,y]=d.useState({}),v=de(t,E=>s(E)),m=Array.from(l.layers),[x]=[...l.layersWithOutsidePointerEventsDisabled].slice(-1),g=m.indexOf(x),b=f?m.indexOf(f):-1,M=l.layersWithOutsidePointerEventsDisabled.size>0,k=b>=g,C=cc(E=>{const O=E.target,j=[...l.branches].some($=>$.contains(O));!k||j||(r==null||r(E),i==null||i(E),E.defaultPrevented||c==null||c())},p),N=lc(E=>{const O=E.target;[...l.branches].some($=>$.contains(O))||(a==null||a(E),i==null||i(E),E.defaultPrevented||c==null||c())},p);return nc(E=>{b===l.layers.size-1&&(o==null||o(E),!E.defaultPrevented&&c&&(E.preventDefault(),c()))},p),d.useEffect(()=>{if(f)return n&&(l.layersWithOutsidePointerEventsDisabled.size===0&&(Cn=p.body.style.pointerEvents,p.body.style.pointerEvents="none"),l.layersWithOutsidePointerEventsDisabled.add(f)),l.layers.add(f),En(),()=>{n&&l.layersWithOutsidePointerEventsDisabled.size===1&&(p.body.style.pointerEvents=Cn)}},[f,p,n,l]),d.useEffect(()=>()=>{f&&(l.layers.delete(f),l.layersWithOutsidePointerEventsDisabled.delete(f),En())},[f,l]),d.useEffect(()=>{const E=()=>y({});return document.addEventListener(qt,E),()=>document.removeEventListener(qt,E)},[]),_.jsx(J.div,{...u,ref:v,style:{pointerEvents:M?k?"auto":"none":void 0,...e.style},onFocusCapture:Q(e.onFocusCapture,N.onFocusCapture),onBlurCapture:Q(e.onBlurCapture,N.onBlurCapture),onPointerDownCapture:Q(e.onPointerDownCapture,C.onPointerDownCapture)})});Jt.displayName=oc;var sc="DismissableLayerBranch",ic=d.forwardRef((e,t)=>{const n=d.useContext(no),o=d.useRef(null),r=de(t,o);return d.useEffect(()=>{const a=o.current;if(a)return n.branches.add(a),()=>{n.branches.delete(a)}},[n.branches]),_.jsx(J.div,{...e,ref:r})});ic.displayName=sc;function cc(e,t=globalThis==null?void 0:globalThis.document){const n=Ue(e),o=d.useRef(!1),r=d.useRef(()=>{});return d.useEffect(()=>{const a=c=>{if(c.target&&!o.current){let u=function(){oo(rc,n,l,{discrete:!0})};const l={originalEvent:c};c.pointerType==="touch"?(t.removeEventListener("click",r.current),r.current=u,t.addEventListener("click",r.current,{once:!0})):u()}else t.removeEventListener("click",r.current);o.current=!1},i=window.setTimeout(()=>{t.addEventListener("pointerdown",a)},0);return()=>{window.clearTimeout(i),t.removeEventListener("pointerdown",a),t.removeEventListener("click",r.current)}},[t,n]),{onPointerDownCapture:()=>o.current=!0}}function lc(e,t=globalThis==null?void 0:globalThis.document){const n=Ue(e),o=d.useRef(!1);return d.useEffect(()=>{const r=a=>{a.target&&!o.current&&oo(ac,n,{originalEvent:a},{discrete:!1})};return t.addEventListener("focusin",r),()=>t.removeEventListener("focusin",r)},[t,n]),{onFocusCapture:()=>o.current=!0,onBlurCapture:()=>o.current=!1}}function En(){const e=new CustomEvent(qt);document.dispatchEvent(e)}function oo(e,t,n,{discrete:o}){const r=n.originalEvent.target,a=new CustomEvent(e,{bubbles:!1,cancelable:!0,detail:n});t&&r.addEventListener(e,t,{once:!0}),o?tc(r,a):r.dispatchEvent(a)}var Dt="focusScope.autoFocusOnMount",$t="focusScope.autoFocusOnUnmount",Nn={bubbles:!1,cancelable:!0},dc="FocusScope",ro=d.forwardRef((e,t)=>{const{loop:n=!1,trapped:o=!1,onMountAutoFocus:r,onUnmountAutoFocus:a,...i}=e,[c,u]=d.useState(null),l=Ue(r),f=Ue(a),s=d.useRef(null),p=de(t,m=>u(m)),y=d.useRef({paused:!1,pause(){this.paused=!0},resume(){this.paused=!1}}).current;d.useEffect(()=>{if(o){let m=function(M){if(y.paused||!c)return;const k=M.target;c.contains(k)?s.current=k:_e(s.current,{select:!0})},x=function(M){if(y.paused||!c)return;const k=M.relatedTarget;k!==null&&(c.contains(k)||_e(s.current,{select:!0}))},g=function(M){if(document.activeElement===document.body)for(const C of M)C.removedNodes.length>0&&_e(c)};document.addEventListener("focusin",m),document.addEventListener("focusout",x);const b=new MutationObserver(g);return c&&b.observe(c,{childList:!0,subtree:!0}),()=>{document.removeEventListener("focusin",m),document.removeEventListener("focusout",x),b.disconnect()}}},[o,c,y.paused]),d.useEffect(()=>{if(c){Rn.add(y);const m=document.activeElement;if(!c.contains(m)){const g=new CustomEvent(Dt,Nn);c.addEventListener(Dt,l),c.dispatchEvent(g),g.defaultPrevented||(uc(mc(ao(c)),{select:!0}),document.activeElement===m&&_e(c))}return()=>{c.removeEventListener(Dt,l),setTimeout(()=>{const g=new CustomEvent($t,Nn);c.addEventListener($t,f),c.dispatchEvent(g),g.defaultPrevented||_e(m??document.body,{select:!0}),c.removeEventListener($t,f),Rn.remove(y)},0)}}},[c,l,f,y]);const v=d.useCallback(m=>{if(!n&&!o||y.paused)return;const x=m.key==="Tab"&&!m.altKey&&!m.ctrlKey&&!m.metaKey,g=document.activeElement;if(x&&g){const b=m.currentTarget,[M,k]=fc(b);M&&k?!m.shiftKey&&g===k?(m.preventDefault(),n&&_e(M,{select:!0})):m.shiftKey&&g===M&&(m.preventDefault(),n&&_e(k,{select:!0})):g===b&&m.preventDefault()}},[n,o,y.paused]);return _.jsx(J.div,{tabIndex:-1,...i,ref:p,onKeyDown:v})});ro.displayName=dc;function uc(e,{select:t=!1}={}){const n=document.activeElement;for(const o of e)if(_e(o,{select:t}),document.activeElement!==n)return}function fc(e){const t=ao(e),n=Sn(t,e),o=Sn(t.reverse(),e);return[n,o]}function ao(e){const t=[],n=document.createTreeWalker(e,NodeFilter.SHOW_ELEMENT,{acceptNode:o=>{const r=o.tagName==="INPUT"&&o.type==="hidden";return o.disabled||o.hidden||r?NodeFilter.FILTER_SKIP:o.tabIndex>=0?NodeFilter.FILTER_ACCEPT:NodeFilter.FILTER_SKIP}});for(;n.nextNode();)t.push(n.currentNode);return t}function Sn(e,t){for(const n of e)if(!hc(n,{upTo:t}))return n}function hc(e,{upTo:t}){if(getComputedStyle(e).visibility==="hidden")return!0;for(;e;){if(t!==void 0&&e===t)return!1;if(getComputedStyle(e).display==="none")return!0;e=e.parentElement}return!1}function pc(e){return e instanceof HTMLInputElement&&"select"in e}function _e(e,{select:t=!1}={}){if(e&&e.focus){const n=document.activeElement;e.focus({preventScroll:!0}),e!==n&&pc(e)&&t&&e.select()}}var Rn=yc();function yc(){let e=[];return{add(t){const n=e[0];t!==n&&(n==null||n.pause()),e=An(e,t),e.unshift(t)},remove(t){var n;e=An(e,t),(n=e[0])==null||n.resume()}}}function An(e,t){const n=[...e],o=n.indexOf(t);return o!==-1&&n.splice(o,1),n}function mc(e){return e.filter(t=>t.tagName!=="A")}var gc="Portal",en=d.forwardRef((e,t)=>{var c;const{container:n,...o}=e,[r,a]=d.useState(!1);Ce(()=>a(!0),[]);const i=n||r&&((c=globalThis==null?void 0:globalThis.document)==null?void 0:c.body);return i?Xn.createPortal(_.jsx(J.div,{...o,ref:t}),i):null});en.displayName=gc;function vc(e,t){return d.useReducer((n,o)=>t[n][o]??n,e)}var Ge=e=>{const{present:t,children:n}=e,o=xc(t),r=typeof n=="function"?n({present:o.isPresent}):d.Children.only(n),a=de(o.ref,bc(r));return typeof n=="function"||o.isPresent?d.cloneElement(r,{ref:a}):null};Ge.displayName="Presence";function xc(e){const[t,n]=d.useState(),o=d.useRef(null),r=d.useRef(e),a=d.useRef("none"),i=e?"mounted":"unmounted",[c,u]=vc(i,{mounted:{UNMOUNT:"unmounted",ANIMATION_OUT:"unmountSuspended"},unmountSuspended:{MOUNT:"mounted",ANIMATION_END:"unmounted"},unmounted:{MOUNT:"mounted"}});return d.useEffect(()=>{const l=ct(o.current);a.current=c==="mounted"?l:"none"},[c]),Ce(()=>{const l=o.current,f=r.current;if(f!==e){const p=a.current,y=ct(l);e?u("MOUNT"):y==="none"||(l==null?void 0:l.display)==="none"?u("UNMOUNT"):u(f&&p!==y?"ANIMATION_OUT":"UNMOUNT"),r.current=e}},[e,u]),Ce(()=>{if(t){let l;const f=t.ownerDocument.defaultView??window,s=y=>{const m=ct(o.current).includes(CSS.escape(y.animationName));if(y.target===t&&m&&(u("ANIMATION_END"),!r.current)){const x=t.style.animationFillMode;t.style.animationFillMode="forwards",l=f.setTimeout(()=>{t.style.animationFillMode==="forwards"&&(t.style.animationFillMode=x)})}},p=y=>{y.target===t&&(a.current=ct(o.current))};return t.addEventListener("animationstart",p),t.addEventListener("animationcancel",s),t.addEventListener("animationend",s),()=>{f.clearTimeout(l),t.removeEventListener("animationstart",p),t.removeEventListener("animationcancel",s),t.removeEventListener("animationend",s)}}else u("ANIMATION_END")},[t,u]),{isPresent:["mounted","unmountSuspended"].includes(c),ref:d.useCallback(l=>{o.current=l?getComputedStyle(l):null,n(l)},[])}}function ct(e){return(e==null?void 0:e.animationName)||"none"}function bc(e){var o,r;let t=(o=Object.getOwnPropertyDescriptor(e.props,"ref"))==null?void 0:o.get,n=t&&"isReactWarning"in t&&t.isReactWarning;return n?e.ref:(t=(r=Object.getOwnPropertyDescriptor(e,"ref"))==null?void 0:r.get,n=t&&"isReactWarning"in t&&t.isReactWarning,n?e.props.ref:e.props.ref||e.ref)}var Lt=0;function wc(){d.useEffect(()=>{const e=document.querySelectorAll("[data-radix-focus-guard]");return document.body.insertAdjacentElement("afterbegin",e[0]??Tn()),document.body.insertAdjacentElement("beforeend",e[1]??Tn()),Lt++,()=>{Lt===1&&document.querySelectorAll("[data-radix-focus-guard]").forEach(t=>t.remove()),Lt--}},[])}function Tn(){const e=document.createElement("span");return e.setAttribute("data-radix-focus-guard",""),e.tabIndex=0,e.style.outline="none",e.style.opacity="0",e.style.position="fixed",e.style.pointerEvents="none",e}var he=function(){return he=Object.assign||function(t){for(var n,o=1,r=arguments.length;o<r;o++){n=arguments[o];for(var a in n)Object.prototype.hasOwnProperty.call(n,a)&&(t[a]=n[a])}return t},he.apply(this,arguments)};function so(e,t){var n={};for(var o in e)Object.prototype.hasOwnProperty.call(e,o)&&t.indexOf(o)<0&&(n[o]=e[o]);if(e!=null&&typeof Object.getOwnPropertySymbols=="function")for(var r=0,o=Object.getOwnPropertySymbols(e);r<o.length;r++)t.indexOf(o[r])<0&&Object.prototype.propertyIsEnumerable.call(e,o[r])&&(n[o[r]]=e[o[r]]);return n}function kc(e,t,n){if(n||arguments.length===2)for(var o=0,r=t.length,a;o<r;o++)(a||!(o in t))&&(a||(a=Array.prototype.slice.call(t,0,o)),a[o]=t[o]);return e.concat(a||Array.prototype.slice.call(t))}var yt="right-scroll-bar-position",mt="width-before-scroll-bar",Mc="with-scroll-bars-hidden",_c="--removed-body-scroll-bar-size";function It(e,t){return typeof e=="function"?e(t):e&&(e.current=t),e}function Cc(e,t){var n=d.useState(function(){return{value:e,callback:t,facade:{get current(){return n.value},set current(o){var r=n.value;r!==o&&(n.value=o,n.callback(o,r))}}}})[0];return n.callback=t,n.facade}var Ec=typeof window<"u"?d.useLayoutEffect:d.useEffect,Pn=new WeakMap;function Nc(e,t){var n=Cc(null,function(o){return e.forEach(function(r){return It(r,o)})});return Ec(function(){var o=Pn.get(n);if(o){var r=new Set(o),a=new Set(e),i=n.current;r.forEach(function(c){a.has(c)||It(c,null)}),a.forEach(function(c){r.has(c)||It(c,i)})}Pn.set(n,e)},[e]),n}function Sc(e){return e}function Rc(e,t){t===void 0&&(t=Sc);var n=[],o=!1,r={read:function(){if(o)throw new Error("Sidecar: could not `read` from an `assigned` medium. `read` could be used only with `useMedium`.");return n.length?n[n.length-1]:e},useMedium:function(a){var i=t(a,o);return n.push(i),function(){n=n.filter(function(c){return c!==i})}},assignSyncMedium:function(a){for(o=!0;n.length;){var i=n;n=[],i.forEach(a)}n={push:function(c){return a(c)},filter:function(){return n}}},assignMedium:function(a){o=!0;var i=[];if(n.length){var c=n;n=[],c.forEach(a),i=n}var u=function(){var f=i;i=[],f.forEach(a)},l=function(){return Promise.resolve().then(u)};l(),n={push:function(f){i.push(f),l()},filter:function(f){return i=i.filter(f),n}}}};return r}function Ac(e){e===void 0&&(e={});var t=Rc(null);return t.options=he({async:!0,ssr:!1},e),t}var io=function(e){var t=e.sideCar,n=so(e,["sideCar"]);if(!t)throw new Error("Sidecar: please provide `sideCar` property to import the right car");var o=t.read();if(!o)throw new Error("Sidecar medium not found");return d.createElement(o,he({},n))};io.isSideCarExport=!0;function Tc(e,t){return e.useMedium(t),io}var co=Ac(),jt=function(){},Mt=d.forwardRef(function(e,t){var n=d.useRef(null),o=d.useState({onScrollCapture:jt,onWheelCapture:jt,onTouchMoveCapture:jt}),r=o[0],a=o[1],i=e.forwardProps,c=e.children,u=e.className,l=e.removeScrollBar,f=e.enabled,s=e.shards,p=e.sideCar,y=e.noRelative,v=e.noIsolation,m=e.inert,x=e.allowPinchZoom,g=e.as,b=g===void 0?"div":g,M=e.gapMode,k=so(e,["forwardProps","children","className","removeScrollBar","enabled","shards","sideCar","noRelative","noIsolation","inert","allowPinchZoom","as","gapMode"]),C=p,N=Nc([n,t]),E=he(he({},k),r);return d.createElement(d.Fragment,null,f&&d.createElement(C,{sideCar:co,removeScrollBar:l,shards:s,noRelative:y,noIsolation:v,inert:m,setCallbacks:a,allowPinchZoom:!!x,lockRef:n,gapMode:M}),i?d.cloneElement(d.Children.only(c),he(he({},E),{ref:N})):d.createElement(b,he({},E,{className:u,ref:N}),c))});Mt.defaultProps={enabled:!0,removeScrollBar:!0,inert:!1};Mt.classNames={fullWidth:mt,zeroRight:yt};var Pc=function(){if(typeof __webpack_nonce__<"u")return __webpack_nonce__};function Oc(){if(!document)return null;var e=document.createElement("style");e.type="text/css";var t=Pc();return t&&e.setAttribute("nonce",t),e}function Dc(e,t){e.styleSheet?e.styleSheet.cssText=t:e.appendChild(document.createTextNode(t))}function $c(e){var t=document.head||document.getElementsByTagName("head")[0];t.appendChild(e)}var Lc=function(){var e=0,t=null;return{add:function(n){e==0&&(t=Oc())&&(Dc(t,n),$c(t)),e++},remove:function(){e--,!e&&t&&(t.parentNode&&t.parentNode.removeChild(t),t=null)}}},Ic=function(){var e=Lc();return function(t,n){d.useEffect(function(){return e.add(t),function(){e.remove()}},[t&&n])}},lo=function(){var e=Ic(),t=function(n){var o=n.styles,r=n.dynamic;return e(o,r),null};return t},jc={left:0,top:0,right:0,gap:0},zt=function(e){return parseInt(e||"",10)||0},zc=function(e){var t=window.getComputedStyle(document.body),n=t[e==="padding"?"paddingLeft":"marginLeft"],o=t[e==="padding"?"paddingTop":"marginTop"],r=t[e==="padding"?"paddingRight":"marginRight"];return[zt(n),zt(o),zt(r)]},Fc=function(e){if(e===void 0&&(e="margin"),typeof window>"u")return jc;var t=zc(e),n=document.documentElement.clientWidth,o=window.innerWidth;return{left:t[0],top:t[1],right:t[2],gap:Math.max(0,o-n+t[2]-t[0])}},Hc=lo(),We="data-scroll-locked",Bc=function(e,t,n,o){var r=e.left,a=e.top,i=e.right,c=e.gap;return n===void 0&&(n="margin"),`
  .`.concat(Mc,` {
   overflow: hidden `).concat(o,`;
   padding-right: `).concat(c,"px ").concat(o,`;
  }
  body[`).concat(We,`] {
    overflow: hidden `).concat(o,`;
    overscroll-behavior: contain;
    `).concat([t&&"position: relative ".concat(o,";"),n==="margin"&&`
    padding-left: `.concat(r,`px;
    padding-top: `).concat(a,`px;
    padding-right: `).concat(i,`px;
    margin-left:0;
    margin-top:0;
    margin-right: `).concat(c,"px ").concat(o,`;
    `),n==="padding"&&"padding-right: ".concat(c,"px ").concat(o,";")].filter(Boolean).join(""),`
  }
  
  .`).concat(yt,` {
    right: `).concat(c,"px ").concat(o,`;
  }
  
  .`).concat(mt,` {
    margin-right: `).concat(c,"px ").concat(o,`;
  }
  
  .`).concat(yt," .").concat(yt,` {
    right: 0 `).concat(o,`;
  }
  
  .`).concat(mt," .").concat(mt,` {
    margin-right: 0 `).concat(o,`;
  }
  
  body[`).concat(We,`] {
    `).concat(_c,": ").concat(c,`px;
  }
`)},On=function(){var e=parseInt(document.body.getAttribute(We)||"0",10);return isFinite(e)?e:0},Vc=function(){d.useEffect(function(){return document.body.setAttribute(We,(On()+1).toString()),function(){var e=On()-1;e<=0?document.body.removeAttribute(We):document.body.setAttribute(We,e.toString())}},[])},Wc=function(e){var t=e.noRelative,n=e.noImportant,o=e.gapMode,r=o===void 0?"margin":o;Vc();var a=d.useMemo(function(){return Fc(r)},[r]);return d.createElement(Hc,{styles:Bc(a,!t,r,n?"":"!important")})},Ut=!1;if(typeof window<"u")try{var lt=Object.defineProperty({},"passive",{get:function(){return Ut=!0,!0}});window.addEventListener("test",lt,lt),window.removeEventListener("test",lt,lt)}catch{Ut=!1}var He=Ut?{passive:!1}:!1,qc=function(e){return e.tagName==="TEXTAREA"},uo=function(e,t){if(!(e instanceof Element))return!1;var n=window.getComputedStyle(e);return n[t]!=="hidden"&&!(n.overflowY===n.overflowX&&!qc(e)&&n[t]==="visible")},Uc=function(e){return uo(e,"overflowY")},Yc=function(e){return uo(e,"overflowX")},Dn=function(e,t){var n=t.ownerDocument,o=t;do{typeof ShadowRoot<"u"&&o instanceof ShadowRoot&&(o=o.host);var r=fo(e,o);if(r){var a=ho(e,o),i=a[1],c=a[2];if(i>c)return!0}o=o.parentNode}while(o&&o!==n.body);return!1},Xc=function(e){var t=e.scrollTop,n=e.scrollHeight,o=e.clientHeight;return[t,n,o]},Gc=function(e){var t=e.scrollLeft,n=e.scrollWidth,o=e.clientWidth;return[t,n,o]},fo=function(e,t){return e==="v"?Uc(t):Yc(t)},ho=function(e,t){return e==="v"?Xc(t):Gc(t)},Zc=function(e,t){return e==="h"&&t==="rtl"?-1:1},Kc=function(e,t,n,o,r){var a=Zc(e,window.getComputedStyle(t).direction),i=a*o,c=n.target,u=t.contains(c),l=!1,f=i>0,s=0,p=0;do{if(!c)break;var y=ho(e,c),v=y[0],m=y[1],x=y[2],g=m-x-a*v;(v||g)&&fo(e,c)&&(s+=g,p+=v);var b=c.parentNode;c=b&&b.nodeType===Node.DOCUMENT_FRAGMENT_NODE?b.host:b}while(!u&&c!==document.body||u&&(t.contains(c)||t===c));return(f&&Math.abs(s)<1||!f&&Math.abs(p)<1)&&(l=!0),l},dt=function(e){return"changedTouches"in e?[e.changedTouches[0].clientX,e.changedTouches[0].clientY]:[0,0]},$n=function(e){return[e.deltaX,e.deltaY]},Ln=function(e){return e&&"current"in e?e.current:e},Qc=function(e,t){return e[0]===t[0]&&e[1]===t[1]},Jc=function(e){return`
  .block-interactivity-`.concat(e,` {pointer-events: none;}
  .allow-interactivity-`).concat(e,` {pointer-events: all;}
`)},el=0,Be=[];function tl(e){var t=d.useRef([]),n=d.useRef([0,0]),o=d.useRef(),r=d.useState(el++)[0],a=d.useState(lo)[0],i=d.useRef(e);d.useEffect(function(){i.current=e},[e]),d.useEffect(function(){if(e.inert){document.body.classList.add("block-interactivity-".concat(r));var m=kc([e.lockRef.current],(e.shards||[]).map(Ln),!0).filter(Boolean);return m.forEach(function(x){return x.classList.add("allow-interactivity-".concat(r))}),function(){document.body.classList.remove("block-interactivity-".concat(r)),m.forEach(function(x){return x.classList.remove("allow-interactivity-".concat(r))})}}},[e.inert,e.lockRef.current,e.shards]);var c=d.useCallback(function(m,x){if("touches"in m&&m.touches.length===2||m.type==="wheel"&&m.ctrlKey)return!i.current.allowPinchZoom;var g=dt(m),b=n.current,M="deltaX"in m?m.deltaX:b[0]-g[0],k="deltaY"in m?m.deltaY:b[1]-g[1],C,N=m.target,E=Math.abs(M)>Math.abs(k)?"h":"v";if("touches"in m&&E==="h"&&N.type==="range")return!1;var O=window.getSelection(),j=O&&O.anchorNode,$=j?j===N||j.contains(N):!1;if($)return!1;var z=Dn(E,N);if(!z)return!0;if(z?C=E:(C=E==="v"?"h":"v",z=Dn(E,N)),!z)return!1;if(!o.current&&"changedTouches"in m&&(M||k)&&(o.current=C),!C)return!0;var F=o.current||C;return Kc(F,x,m,F==="h"?M:k)},[]),u=d.useCallback(function(m){var x=m;if(!(!Be.length||Be[Be.length-1]!==a)){var g="deltaY"in x?$n(x):dt(x),b=t.current.filter(function(C){return C.name===x.type&&(C.target===x.target||x.target===C.shadowParent)&&Qc(C.delta,g)})[0];if(b&&b.should){x.cancelable&&x.preventDefault();return}if(!b){var M=(i.current.shards||[]).map(Ln).filter(Boolean).filter(function(C){return C.contains(x.target)}),k=M.length>0?c(x,M[0]):!i.current.noIsolation;k&&x.cancelable&&x.preventDefault()}}},[]),l=d.useCallback(function(m,x,g,b){var M={name:m,delta:x,target:g,should:b,shadowParent:nl(g)};t.current.push(M),setTimeout(function(){t.current=t.current.filter(function(k){return k!==M})},1)},[]),f=d.useCallback(function(m){n.current=dt(m),o.current=void 0},[]),s=d.useCallback(function(m){l(m.type,$n(m),m.target,c(m,e.lockRef.current))},[]),p=d.useCallback(function(m){l(m.type,dt(m),m.target,c(m,e.lockRef.current))},[]);d.useEffect(function(){return Be.push(a),e.setCallbacks({onScrollCapture:s,onWheelCapture:s,onTouchMoveCapture:p}),document.addEventListener("wheel",u,He),document.addEventListener("touchmove",u,He),document.addEventListener("touchstart",f,He),function(){Be=Be.filter(function(m){return m!==a}),document.removeEventListener("wheel",u,He),document.removeEventListener("touchmove",u,He),document.removeEventListener("touchstart",f,He)}},[]);var y=e.removeScrollBar,v=e.inert;return d.createElement(d.Fragment,null,v?d.createElement(a,{styles:Jc(r)}):null,y?d.createElement(Wc,{noRelative:e.noRelative,gapMode:e.gapMode}):null)}function nl(e){for(var t=null;e!==null;)e instanceof ShadowRoot&&(t=e.host,e=e.host),e=e.parentNode;return t}const ol=Tc(co,tl);var po=d.forwardRef(function(e,t){return d.createElement(Mt,he({},e,{ref:t,sideCar:ol}))});po.classNames=Mt.classNames;var rl=function(e){if(typeof document>"u")return null;var t=Array.isArray(e)?e[0]:e;return t.ownerDocument.body},Ve=new WeakMap,ut=new WeakMap,ft={},Ft=0,yo=function(e){return e&&(e.host||yo(e.parentNode))},al=function(e,t){return t.map(function(n){if(e.contains(n))return n;var o=yo(n);return o&&e.contains(o)?o:(console.error("aria-hidden",n,"in not contained inside",e,". Doing nothing"),null)}).filter(function(n){return!!n})},sl=function(e,t,n,o){var r=al(t,Array.isArray(e)?e:[e]);ft[n]||(ft[n]=new WeakMap);var a=ft[n],i=[],c=new Set,u=new Set(r),l=function(s){!s||c.has(s)||(c.add(s),l(s.parentNode))};r.forEach(l);var f=function(s){!s||u.has(s)||Array.prototype.forEach.call(s.children,function(p){if(c.has(p))f(p);else try{var y=p.getAttribute(o),v=y!==null&&y!=="false",m=(Ve.get(p)||0)+1,x=(a.get(p)||0)+1;Ve.set(p,m),a.set(p,x),i.push(p),m===1&&v&&ut.set(p,!0),x===1&&p.setAttribute(n,"true"),v||p.setAttribute(o,"true")}catch(g){console.error("aria-hidden: cannot operate on ",p,g)}})};return f(t),c.clear(),Ft++,function(){i.forEach(function(s){var p=Ve.get(s)-1,y=a.get(s)-1;Ve.set(s,p),a.set(s,y),p||(ut.has(s)||s.removeAttribute(o),ut.delete(s)),y||s.removeAttribute(n)}),Ft--,Ft||(Ve=new WeakMap,Ve=new WeakMap,ut=new WeakMap,ft={})}},il=function(e,t,n){n===void 0&&(n="data-aria-hidden");var o=Array.from(Array.isArray(e)?e:[e]),r=rl(e);return r?(o.push.apply(o,Array.from(r.querySelectorAll("[aria-live], script"))),sl(o,r,n,"aria-hidden")):function(){return null}},_t="Dialog",[mo]=Qt(_t),[cl,ue]=mo(_t),go=e=>{const{__scopeDialog:t,children:n,open:o,defaultOpen:r,onOpenChange:a,modal:i=!0}=e,c=d.useRef(null),u=d.useRef(null),[l,f]=Jn({prop:o,defaultProp:r??!1,onChange:a,caller:_t});return _.jsx(cl,{scope:t,triggerRef:c,contentRef:u,contentId:pt(),titleId:pt(),descriptionId:pt(),open:l,onOpenChange:f,onOpenToggle:d.useCallback(()=>f(s=>!s),[f]),modal:i,children:n})};go.displayName=_t;var vo="DialogTrigger",ll=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(vo,n),a=de(t,r.triggerRef);return _.jsx(J.button,{type:"button","aria-haspopup":"dialog","aria-expanded":r.open,"aria-controls":r.contentId,"data-state":on(r.open),...o,ref:a,onClick:Q(e.onClick,r.onOpenToggle)})});ll.displayName=vo;var tn="DialogPortal",[dl,xo]=mo(tn,{forceMount:void 0}),bo=e=>{const{__scopeDialog:t,forceMount:n,children:o,container:r}=e,a=ue(tn,t);return _.jsx(dl,{scope:t,forceMount:n,children:d.Children.map(o,i=>_.jsx(Ge,{present:n||a.open,children:_.jsx(en,{asChild:!0,container:r,children:i})}))})};bo.displayName=tn;var vt="DialogOverlay",wo=d.forwardRef((e,t)=>{const n=xo(vt,e.__scopeDialog),{forceMount:o=n.forceMount,...r}=e,a=ue(vt,e.__scopeDialog);return a.modal?_.jsx(Ge,{present:o||a.open,children:_.jsx(fl,{...r,ref:t})}):null});wo.displayName=vt;var ul=eo("DialogOverlay.RemoveScroll"),fl=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(vt,n);return _.jsx(po,{as:ul,allowPinchZoom:!0,shards:[r.contentRef],children:_.jsx(J.div,{"data-state":on(r.open),...o,ref:t,style:{pointerEvents:"auto",...o.style}})})}),De="DialogContent",ko=d.forwardRef((e,t)=>{const n=xo(De,e.__scopeDialog),{forceMount:o=n.forceMount,...r}=e,a=ue(De,e.__scopeDialog);return _.jsx(Ge,{present:o||a.open,children:a.modal?_.jsx(hl,{...r,ref:t}):_.jsx(pl,{...r,ref:t})})});ko.displayName=De;var hl=d.forwardRef((e,t)=>{const n=ue(De,e.__scopeDialog),o=d.useRef(null),r=de(t,n.contentRef,o);return d.useEffect(()=>{const a=o.current;if(a)return il(a)},[]),_.jsx(Mo,{...e,ref:r,trapFocus:n.open,disableOutsidePointerEvents:!0,onCloseAutoFocus:Q(e.onCloseAutoFocus,a=>{var i;a.preventDefault(),(i=n.triggerRef.current)==null||i.focus()}),onPointerDownOutside:Q(e.onPointerDownOutside,a=>{const i=a.detail.originalEvent,c=i.button===0&&i.ctrlKey===!0;(i.button===2||c)&&a.preventDefault()}),onFocusOutside:Q(e.onFocusOutside,a=>a.preventDefault())})}),pl=d.forwardRef((e,t)=>{const n=ue(De,e.__scopeDialog),o=d.useRef(!1),r=d.useRef(!1);return _.jsx(Mo,{...e,ref:t,trapFocus:!1,disableOutsidePointerEvents:!1,onCloseAutoFocus:a=>{var i,c;(i=e.onCloseAutoFocus)==null||i.call(e,a),a.defaultPrevented||(o.current||(c=n.triggerRef.current)==null||c.focus(),a.preventDefault()),o.current=!1,r.current=!1},onInteractOutside:a=>{var u,l;(u=e.onInteractOutside)==null||u.call(e,a),a.defaultPrevented||(o.current=!0,a.detail.originalEvent.type==="pointerdown"&&(r.current=!0));const i=a.target;((l=n.triggerRef.current)==null?void 0:l.contains(i))&&a.preventDefault(),a.detail.originalEvent.type==="focusin"&&r.current&&a.preventDefault()}})}),Mo=d.forwardRef((e,t)=>{const{__scopeDialog:n,trapFocus:o,onOpenAutoFocus:r,onCloseAutoFocus:a,...i}=e,c=ue(De,n),u=d.useRef(null),l=de(t,u);return wc(),_.jsxs(_.Fragment,{children:[_.jsx(ro,{asChild:!0,loop:!0,trapped:o,onMountAutoFocus:r,onUnmountAutoFocus:a,children:_.jsx(Jt,{role:"dialog",id:c.contentId,"aria-describedby":c.descriptionId,"aria-labelledby":c.titleId,"data-state":on(c.open),...i,ref:l,onDismiss:()=>c.onOpenChange(!1)})}),_.jsxs(_.Fragment,{children:[_.jsx(yl,{titleId:c.titleId}),_.jsx(gl,{contentRef:u,descriptionId:c.descriptionId})]})]})}),nn="DialogTitle",_o=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(nn,n);return _.jsx(J.h2,{id:r.titleId,...o,ref:t})});_o.displayName=nn;var Co="DialogDescription",Eo=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(Co,n);return _.jsx(J.p,{id:r.descriptionId,...o,ref:t})});Eo.displayName=Co;var No="DialogClose",So=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(No,n);return _.jsx(J.button,{type:"button",...o,ref:t,onClick:Q(e.onClick,()=>r.onOpenChange(!1))})});So.displayName=No;function on(e){return e?"open":"closed"}var Ro="DialogTitleWarning",[e0,Ao]=Bi(Ro,{contentName:De,titleName:nn,docsSlug:"dialog"}),yl=({titleId:e})=>{const t=Ao(Ro),n=`\`${t.contentName}\` requires a \`${t.titleName}\` for the component to be accessible for screen reader users.

If you want to hide the \`${t.titleName}\`, you can wrap it with our VisuallyHidden component.

For more information, see https://radix-ui.com/primitives/docs/components/${t.docsSlug}`;return d.useEffect(()=>{e&&(document.getElementById(e)||console.error(n))},[n,e]),null},ml="DialogDescriptionWarning",gl=({contentRef:e,descriptionId:t})=>{const o=`Warning: Missing \`Description\` or \`aria-describedby={undefined}\` for {${Ao(ml).contentName}}.`;return d.useEffect(()=>{var a;const r=(a=e.current)==null?void 0:a.getAttribute("aria-describedby");t&&r&&(document.getElementById(t)||console.warn(o))},[o,e,t]),null},t0=go,n0=bo,o0=wo,r0=ko,a0=_o,s0=Eo,i0=So;const vl=["top","right","bottom","left"],Ee=Math.min,ne=Math.max,xt=Math.round,ht=Math.floor,ye=e=>({x:e,y:e}),xl={left:"right",right:"left",bottom:"top",top:"bottom"};function Yt(e,t,n){return ne(e,Ee(t,n))}function be(e,t){return typeof e=="function"?e(t):e}function we(e){return e.split("-")[0]}function Ze(e){return e.split("-")[1]}function rn(e){return e==="x"?"y":"x"}function an(e){return e==="y"?"height":"width"}function pe(e){const t=e[0];return t==="t"||t==="b"?"y":"x"}function sn(e){return rn(pe(e))}function bl(e,t,n){n===void 0&&(n=!1);const o=Ze(e),r=sn(e),a=an(r);let i=r==="x"?o===(n?"end":"start")?"right":"left":o==="start"?"bottom":"top";return t.reference[a]>t.floating[a]&&(i=bt(i)),[i,bt(i)]}function wl(e){const t=bt(e);return[Xt(e),t,Xt(t)]}function Xt(e){return e.includes("start")?e.replace("start","end"):e.replace("end","start")}const In=["left","right"],jn=["right","left"],kl=["top","bottom"],Ml=["bottom","top"];function _l(e,t,n){switch(e){case"top":case"bottom":return n?t?jn:In:t?In:jn;case"left":case"right":return t?kl:Ml;default:return[]}}function Cl(e,t,n,o){const r=Ze(e);let a=_l(we(e),n==="start",o);return r&&(a=a.map(i=>i+"-"+r),t&&(a=a.concat(a.map(Xt)))),a}function bt(e){const t=we(e);return xl[t]+e.slice(t.length)}function El(e){return{top:0,right:0,bottom:0,left:0,...e}}function To(e){return typeof e!="number"?El(e):{top:e,right:e,bottom:e,left:e}}function wt(e){const{x:t,y:n,width:o,height:r}=e;return{width:o,height:r,top:n,left:t,right:t+o,bottom:n+r,x:t,y:n}}function zn(e,t,n){let{reference:o,floating:r}=e;const a=pe(t),i=sn(t),c=an(i),u=we(t),l=a==="y",f=o.x+o.width/2-r.width/2,s=o.y+o.height/2-r.height/2,p=o[c]/2-r[c]/2;let y;switch(u){case"top":y={x:f,y:o.y-r.height};break;case"bottom":y={x:f,y:o.y+o.height};break;case"right":y={x:o.x+o.width,y:s};break;case"left":y={x:o.x-r.width,y:s};break;default:y={x:o.x,y:o.y}}switch(Ze(t)){case"start":y[i]-=p*(n&&l?-1:1);break;case"end":y[i]+=p*(n&&l?-1:1);break}return y}async function Nl(e,t){var n;t===void 0&&(t={});const{x:o,y:r,platform:a,rects:i,elements:c,strategy:u}=e,{boundary:l="clippingAncestors",rootBoundary:f="viewport",elementContext:s="floating",altBoundary:p=!1,padding:y=0}=be(t,e),v=To(y),x=c[p?s==="floating"?"reference":"floating":s],g=wt(await a.getClippingRect({element:(n=await(a.isElement==null?void 0:a.isElement(x)))==null||n?x:x.contextElement||await(a.getDocumentElement==null?void 0:a.getDocumentElement(c.floating)),boundary:l,rootBoundary:f,strategy:u})),b=s==="floating"?{x:o,y:r,width:i.floating.width,height:i.floating.height}:i.reference,M=await(a.getOffsetParent==null?void 0:a.getOffsetParent(c.floating)),k=await(a.isElement==null?void 0:a.isElement(M))?await(a.getScale==null?void 0:a.getScale(M))||{x:1,y:1}:{x:1,y:1},C=wt(a.convertOffsetParentRelativeRectToViewportRelativeRect?await a.convertOffsetParentRelativeRectToViewportRelativeRect({elements:c,rect:b,offsetParent:M,strategy:u}):b);return{top:(g.top-C.top+v.top)/k.y,bottom:(C.bottom-g.bottom+v.bottom)/k.y,left:(g.left-C.left+v.left)/k.x,right:(C.right-g.right+v.right)/k.x}}const Sl=50,Rl=async(e,t,n)=>{const{placement:o="bottom",strategy:r="absolute",middleware:a=[],platform:i}=n,c=i.detectOverflow?i:{...i,detectOverflow:Nl},u=await(i.isRTL==null?void 0:i.isRTL(t));let l=await i.getElementRects({reference:e,floating:t,strategy:r}),{x:f,y:s}=zn(l,o,u),p=o,y=0;const v={};for(let m=0;m<a.length;m++){const x=a[m];if(!x)continue;const{name:g,fn:b}=x,{x:M,y:k,data:C,reset:N}=await b({x:f,y:s,initialPlacement:o,placement:p,strategy:r,middlewareData:v,rects:l,platform:c,elements:{reference:e,floating:t}});f=M??f,s=k??s,v[g]={...v[g],...C},N&&y<Sl&&(y++,typeof N=="object"&&(N.placement&&(p=N.placement),N.rects&&(l=N.rects===!0?await i.getElementRects({reference:e,floating:t,strategy:r}):N.rects),{x:f,y:s}=zn(l,p,u)),m=-1)}return{x:f,y:s,placement:p,strategy:r,middlewareData:v}},Al=e=>({name:"arrow",options:e,async fn(t){const{x:n,y:o,placement:r,rects:a,platform:i,elements:c,middlewareData:u}=t,{element:l,padding:f=0}=be(e,t)||{};if(l==null)return{};const s=To(f),p={x:n,y:o},y=sn(r),v=an(y),m=await i.getDimensions(l),x=y==="y",g=x?"top":"left",b=x?"bottom":"right",M=x?"clientHeight":"clientWidth",k=a.reference[v]+a.reference[y]-p[y]-a.floating[v],C=p[y]-a.reference[y],N=await(i.getOffsetParent==null?void 0:i.getOffsetParent(l));let E=N?N[M]:0;(!E||!await(i.isElement==null?void 0:i.isElement(N)))&&(E=c.floating[M]||a.floating[v]);const O=k/2-C/2,j=E/2-m[v]/2-1,$=Ee(s[g],j),z=Ee(s[b],j),F=$,D=E-m[v]-z,I=E/2-m[v]/2+O,q=Yt(F,I,D),S=!u.arrow&&Ze(r)!=null&&I!==q&&a.reference[v]/2-(I<F?$:z)-m[v]/2<0,T=S?I<F?I-F:I-D:0;return{[y]:p[y]+T,data:{[y]:q,centerOffset:I-q-T,...S&&{alignmentOffset:T}},reset:S}}}),Tl=function(e){return e===void 0&&(e={}),{name:"flip",options:e,async fn(t){var n,o;const{placement:r,middlewareData:a,rects:i,initialPlacement:c,platform:u,elements:l}=t,{mainAxis:f=!0,crossAxis:s=!0,fallbackPlacements:p,fallbackStrategy:y="bestFit",fallbackAxisSideDirection:v="none",flipAlignment:m=!0,...x}=be(e,t);if((n=a.arrow)!=null&&n.alignmentOffset)return{};const g=we(r),b=pe(c),M=we(c)===c,k=await(u.isRTL==null?void 0:u.isRTL(l.floating)),C=p||(M||!m?[bt(c)]:wl(c)),N=v!=="none";!p&&N&&C.push(...Cl(c,m,v,k));const E=[c,...C],O=await u.detectOverflow(t,x),j=[];let $=((o=a.flip)==null?void 0:o.overflows)||[];if(f&&j.push(O[g]),s){const I=bl(r,i,k);j.push(O[I[0]],O[I[1]])}if($=[...$,{placement:r,overflows:j}],!j.every(I=>I<=0)){var z,F;const I=(((z=a.flip)==null?void 0:z.index)||0)+1,q=E[I];if(q&&(!(s==="alignment"?b!==pe(q):!1)||$.every(R=>pe(R.placement)===b?R.overflows[0]>0:!0)))return{data:{index:I,overflows:$},reset:{placement:q}};let S=(F=$.filter(T=>T.overflows[0]<=0).sort((T,R)=>T.overflows[1]-R.overflows[1])[0])==null?void 0:F.placement;if(!S)switch(y){case"bestFit":{var D;const T=(D=$.filter(R=>{if(N){const H=pe(R.placement);return H===b||H==="y"}return!0}).map(R=>[R.placement,R.overflows.filter(H=>H>0).reduce((H,W)=>H+W,0)]).sort((R,H)=>R[1]-H[1])[0])==null?void 0:D[0];T&&(S=T);break}case"initialPlacement":S=c;break}if(r!==S)return{reset:{placement:S}}}return{}}}};function Fn(e,t){return{top:e.top-t.height,right:e.right-t.width,bottom:e.bottom-t.height,left:e.left-t.width}}function Hn(e){return vl.some(t=>e[t]>=0)}const Pl=function(e){return e===void 0&&(e={}),{name:"hide",options:e,async fn(t){const{rects:n,platform:o}=t,{strategy:r="referenceHidden",...a}=be(e,t);switch(r){case"referenceHidden":{const i=await o.detectOverflow(t,{...a,elementContext:"reference"}),c=Fn(i,n.reference);return{data:{referenceHiddenOffsets:c,referenceHidden:Hn(c)}}}case"escaped":{const i=await o.detectOverflow(t,{...a,altBoundary:!0}),c=Fn(i,n.floating);return{data:{escapedOffsets:c,escaped:Hn(c)}}}default:return{}}}}},Po=new Set(["left","top"]);async function Ol(e,t){const{placement:n,platform:o,elements:r}=e,a=await(o.isRTL==null?void 0:o.isRTL(r.floating)),i=we(n),c=Ze(n),u=pe(n)==="y",l=Po.has(i)?-1:1,f=a&&u?-1:1,s=be(t,e);let{mainAxis:p,crossAxis:y,alignmentAxis:v}=typeof s=="number"?{mainAxis:s,crossAxis:0,alignmentAxis:null}:{mainAxis:s.mainAxis||0,crossAxis:s.crossAxis||0,alignmentAxis:s.alignmentAxis};return c&&typeof v=="number"&&(y=c==="end"?v*-1:v),u?{x:y*f,y:p*l}:{x:p*l,y:y*f}}const Dl=function(e){return e===void 0&&(e=0),{name:"offset",options:e,async fn(t){var n,o;const{x:r,y:a,placement:i,middlewareData:c}=t,u=await Ol(t,e);return i===((n=c.offset)==null?void 0:n.placement)&&(o=c.arrow)!=null&&o.alignmentOffset?{}:{x:r+u.x,y:a+u.y,data:{...u,placement:i}}}}},$l=function(e){return e===void 0&&(e={}),{name:"shift",options:e,async fn(t){const{x:n,y:o,placement:r,platform:a}=t,{mainAxis:i=!0,crossAxis:c=!1,limiter:u={fn:g=>{let{x:b,y:M}=g;return{x:b,y:M}}},...l}=be(e,t),f={x:n,y:o},s=await a.detectOverflow(t,l),p=pe(we(r)),y=rn(p);let v=f[y],m=f[p];if(i){const g=y==="y"?"top":"left",b=y==="y"?"bottom":"right",M=v+s[g],k=v-s[b];v=Yt(M,v,k)}if(c){const g=p==="y"?"top":"left",b=p==="y"?"bottom":"right",M=m+s[g],k=m-s[b];m=Yt(M,m,k)}const x=u.fn({...t,[y]:v,[p]:m});return{...x,data:{x:x.x-n,y:x.y-o,enabled:{[y]:i,[p]:c}}}}}},Ll=function(e){return e===void 0&&(e={}),{options:e,fn(t){const{x:n,y:o,placement:r,rects:a,middlewareData:i}=t,{offset:c=0,mainAxis:u=!0,crossAxis:l=!0}=be(e,t),f={x:n,y:o},s=pe(r),p=rn(s);let y=f[p],v=f[s];const m=be(c,t),x=typeof m=="number"?{mainAxis:m,crossAxis:0}:{mainAxis:0,crossAxis:0,...m};if(u){const M=p==="y"?"height":"width",k=a.reference[p]-a.floating[M]+x.mainAxis,C=a.reference[p]+a.reference[M]-x.mainAxis;y<k?y=k:y>C&&(y=C)}if(l){var g,b;const M=p==="y"?"width":"height",k=Po.has(we(r)),C=a.reference[s]-a.floating[M]+(k&&((g=i.offset)==null?void 0:g[s])||0)+(k?0:x.crossAxis),N=a.reference[s]+a.reference[M]+(k?0:((b=i.offset)==null?void 0:b[s])||0)-(k?x.crossAxis:0);v<C?v=C:v>N&&(v=N)}return{[p]:y,[s]:v}}}},Il=function(e){return e===void 0&&(e={}),{name:"size",options:e,async fn(t){var n,o;const{placement:r,rects:a,platform:i,elements:c}=t,{apply:u=()=>{},...l}=be(e,t),f=await i.detectOverflow(t,l),s=we(r),p=Ze(r),y=pe(r)==="y",{width:v,height:m}=a.floating;let x,g;s==="top"||s==="bottom"?(x=s,g=p===(await(i.isRTL==null?void 0:i.isRTL(c.floating))?"start":"end")?"left":"right"):(g=s,x=p==="end"?"top":"bottom");const b=m-f.top-f.bottom,M=v-f.left-f.right,k=Ee(m-f[x],b),C=Ee(v-f[g],M),N=!t.middlewareData.shift;let E=k,O=C;if((n=t.middlewareData.shift)!=null&&n.enabled.x&&(O=M),(o=t.middlewareData.shift)!=null&&o.enabled.y&&(E=b),N&&!p){const $=ne(f.left,0),z=ne(f.right,0),F=ne(f.top,0),D=ne(f.bottom,0);y?O=v-2*($!==0||z!==0?$+z:ne(f.left,f.right)):E=m-2*(F!==0||D!==0?F+D:ne(f.top,f.bottom))}await u({...t,availableWidth:O,availableHeight:E});const j=await i.getDimensions(c.floating);return v!==j.width||m!==j.height?{reset:{rects:!0}}:{}}}};function Ct(){return typeof window<"u"}function Ke(e){return Oo(e)?(e.nodeName||"").toLowerCase():"#document"}function oe(e){var t;return(e==null||(t=e.ownerDocument)==null?void 0:t.defaultView)||window}function me(e){var t;return(t=(Oo(e)?e.ownerDocument:e.document)||window.document)==null?void 0:t.documentElement}function Oo(e){return Ct()?e instanceof Node||e instanceof oe(e).Node:!1}function ce(e){return Ct()?e instanceof Element||e instanceof oe(e).Element:!1}function ke(e){return Ct()?e instanceof HTMLElement||e instanceof oe(e).HTMLElement:!1}function Bn(e){return!Ct()||typeof ShadowRoot>"u"?!1:e instanceof ShadowRoot||e instanceof oe(e).ShadowRoot}function et(e){const{overflow:t,overflowX:n,overflowY:o,display:r}=le(e);return/auto|scroll|overlay|hidden|clip/.test(t+o+n)&&r!=="inline"&&r!=="contents"}function jl(e){return/^(table|td|th)$/.test(Ke(e))}function Et(e){try{if(e.matches(":popover-open"))return!0}catch{}try{return e.matches(":modal")}catch{return!1}}const zl=/transform|translate|scale|rotate|perspective|filter/,Fl=/paint|layout|strict|content/,Oe=e=>!!e&&e!=="none";let Ht;function cn(e){const t=ce(e)?le(e):e;return Oe(t.transform)||Oe(t.translate)||Oe(t.scale)||Oe(t.rotate)||Oe(t.perspective)||!ln()&&(Oe(t.backdropFilter)||Oe(t.filter))||zl.test(t.willChange||"")||Fl.test(t.contain||"")}function Hl(e){let t=Ne(e);for(;ke(t)&&!Ye(t);){if(cn(t))return t;if(Et(t))return null;t=Ne(t)}return null}function ln(){return Ht==null&&(Ht=typeof CSS<"u"&&CSS.supports&&CSS.supports("-webkit-backdrop-filter","none")),Ht}function Ye(e){return/^(html|body|#document)$/.test(Ke(e))}function le(e){return oe(e).getComputedStyle(e)}function Nt(e){return ce(e)?{scrollLeft:e.scrollLeft,scrollTop:e.scrollTop}:{scrollLeft:e.scrollX,scrollTop:e.scrollY}}function Ne(e){if(Ke(e)==="html")return e;const t=e.assignedSlot||e.parentNode||Bn(e)&&e.host||me(e);return Bn(t)?t.host:t}function Do(e){const t=Ne(e);return Ye(t)?e.ownerDocument?e.ownerDocument.body:e.body:ke(t)&&et(t)?t:Do(t)}function Qe(e,t,n){var o;t===void 0&&(t=[]),n===void 0&&(n=!0);const r=Do(e),a=r===((o=e.ownerDocument)==null?void 0:o.body),i=oe(r);if(a){const c=Gt(i);return t.concat(i,i.visualViewport||[],et(r)?r:[],c&&n?Qe(c):[])}else return t.concat(r,Qe(r,[],n))}function Gt(e){return e.parent&&Object.getPrototypeOf(e.parent)?e.frameElement:null}function $o(e){const t=le(e);let n=parseFloat(t.width)||0,o=parseFloat(t.height)||0;const r=ke(e),a=r?e.offsetWidth:n,i=r?e.offsetHeight:o,c=xt(n)!==a||xt(o)!==i;return c&&(n=a,o=i),{width:n,height:o,$:c}}function dn(e){return ce(e)?e:e.contextElement}function qe(e){const t=dn(e);if(!ke(t))return ye(1);const n=t.getBoundingClientRect(),{width:o,height:r,$:a}=$o(t);let i=(a?xt(n.width):n.width)/o,c=(a?xt(n.height):n.height)/r;return(!i||!Number.isFinite(i))&&(i=1),(!c||!Number.isFinite(c))&&(c=1),{x:i,y:c}}const Bl=ye(0);function Lo(e){const t=oe(e);return!ln()||!t.visualViewport?Bl:{x:t.visualViewport.offsetLeft,y:t.visualViewport.offsetTop}}function Vl(e,t,n){return t===void 0&&(t=!1),!n||t&&n!==oe(e)?!1:t}function $e(e,t,n,o){t===void 0&&(t=!1),n===void 0&&(n=!1);const r=e.getBoundingClientRect(),a=dn(e);let i=ye(1);t&&(o?ce(o)&&(i=qe(o)):i=qe(e));const c=Vl(a,n,o)?Lo(a):ye(0);let u=(r.left+c.x)/i.x,l=(r.top+c.y)/i.y,f=r.width/i.x,s=r.height/i.y;if(a){const p=oe(a),y=o&&ce(o)?oe(o):o;let v=p,m=Gt(v);for(;m&&o&&y!==v;){const x=qe(m),g=m.getBoundingClientRect(),b=le(m),M=g.left+(m.clientLeft+parseFloat(b.paddingLeft))*x.x,k=g.top+(m.clientTop+parseFloat(b.paddingTop))*x.y;u*=x.x,l*=x.y,f*=x.x,s*=x.y,u+=M,l+=k,v=oe(m),m=Gt(v)}}return wt({width:f,height:s,x:u,y:l})}function St(e,t){const n=Nt(e).scrollLeft;return t?t.left+n:$e(me(e)).left+n}function Io(e,t){const n=e.getBoundingClientRect(),o=n.left+t.scrollLeft-St(e,n),r=n.top+t.scrollTop;return{x:o,y:r}}function Wl(e){let{elements:t,rect:n,offsetParent:o,strategy:r}=e;const a=r==="fixed",i=me(o),c=t?Et(t.floating):!1;if(o===i||c&&a)return n;let u={scrollLeft:0,scrollTop:0},l=ye(1);const f=ye(0),s=ke(o);if((s||!s&&!a)&&((Ke(o)!=="body"||et(i))&&(u=Nt(o)),s)){const y=$e(o);l=qe(o),f.x=y.x+o.clientLeft,f.y=y.y+o.clientTop}const p=i&&!s&&!a?Io(i,u):ye(0);return{width:n.width*l.x,height:n.height*l.y,x:n.x*l.x-u.scrollLeft*l.x+f.x+p.x,y:n.y*l.y-u.scrollTop*l.y+f.y+p.y}}function ql(e){return Array.from(e.getClientRects())}function Ul(e){const t=me(e),n=Nt(e),o=e.ownerDocument.body,r=ne(t.scrollWidth,t.clientWidth,o.scrollWidth,o.clientWidth),a=ne(t.scrollHeight,t.clientHeight,o.scrollHeight,o.clientHeight);let i=-n.scrollLeft+St(e);const c=-n.scrollTop;return le(o).direction==="rtl"&&(i+=ne(t.clientWidth,o.clientWidth)-r),{width:r,height:a,x:i,y:c}}const Vn=25;function Yl(e,t){const n=oe(e),o=me(e),r=n.visualViewport;let a=o.clientWidth,i=o.clientHeight,c=0,u=0;if(r){a=r.width,i=r.height;const f=ln();(!f||f&&t==="fixed")&&(c=r.offsetLeft,u=r.offsetTop)}const l=St(o);if(l<=0){const f=o.ownerDocument,s=f.body,p=getComputedStyle(s),y=f.compatMode==="CSS1Compat"&&parseFloat(p.marginLeft)+parseFloat(p.marginRight)||0,v=Math.abs(o.clientWidth-s.clientWidth-y);v<=Vn&&(a-=v)}else l<=Vn&&(a+=l);return{width:a,height:i,x:c,y:u}}function Xl(e,t){const n=$e(e,!0,t==="fixed"),o=n.top+e.clientTop,r=n.left+e.clientLeft,a=ke(e)?qe(e):ye(1),i=e.clientWidth*a.x,c=e.clientHeight*a.y,u=r*a.x,l=o*a.y;return{width:i,height:c,x:u,y:l}}function Wn(e,t,n){let o;if(t==="viewport")o=Yl(e,n);else if(t==="document")o=Ul(me(e));else if(ce(t))o=Xl(t,n);else{const r=Lo(e);o={x:t.x-r.x,y:t.y-r.y,width:t.width,height:t.height}}return wt(o)}function jo(e,t){const n=Ne(e);return n===t||!ce(n)||Ye(n)?!1:le(n).position==="fixed"||jo(n,t)}function Gl(e,t){const n=t.get(e);if(n)return n;let o=Qe(e,[],!1).filter(c=>ce(c)&&Ke(c)!=="body"),r=null;const a=le(e).position==="fixed";let i=a?Ne(e):e;for(;ce(i)&&!Ye(i);){const c=le(i),u=cn(i);!u&&c.position==="fixed"&&(r=null),(a?!u&&!r:!u&&c.position==="static"&&!!r&&(r.position==="absolute"||r.position==="fixed")||et(i)&&!u&&jo(e,i))?o=o.filter(f=>f!==i):r=c,i=Ne(i)}return t.set(e,o),o}function Zl(e){let{element:t,boundary:n,rootBoundary:o,strategy:r}=e;const i=[...n==="clippingAncestors"?Et(t)?[]:Gl(t,this._c):[].concat(n),o],c=Wn(t,i[0],r);let u=c.top,l=c.right,f=c.bottom,s=c.left;for(let p=1;p<i.length;p++){const y=Wn(t,i[p],r);u=ne(y.top,u),l=Ee(y.right,l),f=Ee(y.bottom,f),s=ne(y.left,s)}return{width:l-s,height:f-u,x:s,y:u}}function Kl(e){const{width:t,height:n}=$o(e);return{width:t,height:n}}function Ql(e,t,n){const o=ke(t),r=me(t),a=n==="fixed",i=$e(e,!0,a,t);let c={scrollLeft:0,scrollTop:0};const u=ye(0);function l(){u.x=St(r)}if(o||!o&&!a)if((Ke(t)!=="body"||et(r))&&(c=Nt(t)),o){const y=$e(t,!0,a,t);u.x=y.x+t.clientLeft,u.y=y.y+t.clientTop}else r&&l();a&&!o&&r&&l();const f=r&&!o&&!a?Io(r,c):ye(0),s=i.left+c.scrollLeft-u.x-f.x,p=i.top+c.scrollTop-u.y-f.y;return{x:s,y:p,width:i.width,height:i.height}}function Bt(e){return le(e).position==="static"}function qn(e,t){if(!ke(e)||le(e).position==="fixed")return null;if(t)return t(e);let n=e.offsetParent;return me(e)===n&&(n=n.ownerDocument.body),n}function zo(e,t){const n=oe(e);if(Et(e))return n;if(!ke(e)){let r=Ne(e);for(;r&&!Ye(r);){if(ce(r)&&!Bt(r))return r;r=Ne(r)}return n}let o=qn(e,t);for(;o&&jl(o)&&Bt(o);)o=qn(o,t);return o&&Ye(o)&&Bt(o)&&!cn(o)?n:o||Hl(e)||n}const Jl=async function(e){const t=this.getOffsetParent||zo,n=this.getDimensions,o=await n(e.floating);return{reference:Ql(e.reference,await t(e.floating),e.strategy),floating:{x:0,y:0,width:o.width,height:o.height}}};function ed(e){return le(e).direction==="rtl"}const td={convertOffsetParentRelativeRectToViewportRelativeRect:Wl,getDocumentElement:me,getClippingRect:Zl,getOffsetParent:zo,getElementRects:Jl,getClientRects:ql,getDimensions:Kl,getScale:qe,isElement:ce,isRTL:ed};function Fo(e,t){return e.x===t.x&&e.y===t.y&&e.width===t.width&&e.height===t.height}function nd(e,t){let n=null,o;const r=me(e);function a(){var c;clearTimeout(o),(c=n)==null||c.disconnect(),n=null}function i(c,u){c===void 0&&(c=!1),u===void 0&&(u=1),a();const l=e.getBoundingClientRect(),{left:f,top:s,width:p,height:y}=l;if(c||t(),!p||!y)return;const v=ht(s),m=ht(r.clientWidth-(f+p)),x=ht(r.clientHeight-(s+y)),g=ht(f),M={rootMargin:-v+"px "+-m+"px "+-x+"px "+-g+"px",threshold:ne(0,Ee(1,u))||1};let k=!0;function C(N){const E=N[0].intersectionRatio;if(E!==u){if(!k)return i();E?i(!1,E):o=setTimeout(()=>{i(!1,1e-7)},1e3)}E===1&&!Fo(l,e.getBoundingClientRect())&&i(),k=!1}try{n=new IntersectionObserver(C,{...M,root:r.ownerDocument})}catch{n=new IntersectionObserver(C,M)}n.observe(e)}return i(!0),a}function od(e,t,n,o){o===void 0&&(o={});const{ancestorScroll:r=!0,ancestorResize:a=!0,elementResize:i=typeof ResizeObserver=="function",layoutShift:c=typeof IntersectionObserver=="function",animationFrame:u=!1}=o,l=dn(e),f=r||a?[...l?Qe(l):[],...t?Qe(t):[]]:[];f.forEach(g=>{r&&g.addEventListener("scroll",n,{passive:!0}),a&&g.addEventListener("resize",n)});const s=l&&c?nd(l,n):null;let p=-1,y=null;i&&(y=new ResizeObserver(g=>{let[b]=g;b&&b.target===l&&y&&t&&(y.unobserve(t),cancelAnimationFrame(p),p=requestAnimationFrame(()=>{var M;(M=y)==null||M.observe(t)})),n()}),l&&!u&&y.observe(l),t&&y.observe(t));let v,m=u?$e(e):null;u&&x();function x(){const g=$e(e);m&&!Fo(m,g)&&n(),m=g,v=requestAnimationFrame(x)}return n(),()=>{var g;f.forEach(b=>{r&&b.removeEventListener("scroll",n),a&&b.removeEventListener("resize",n)}),s==null||s(),(g=y)==null||g.disconnect(),y=null,u&&cancelAnimationFrame(v)}}const rd=Dl,ad=$l,sd=Tl,id=Il,cd=Pl,Un=Al,ld=Ll,dd=(e,t,n)=>{const o=new Map,r={platform:td,...n},a={...r.platform,_c:o};return Rl(e,t,{...r,platform:a})};var ud=typeof document<"u",fd=function(){},gt=ud?d.useLayoutEffect:fd;function kt(e,t){if(e===t)return!0;if(typeof e!=typeof t)return!1;if(typeof e=="function"&&e.toString()===t.toString())return!0;let n,o,r;if(e&&t&&typeof e=="object"){if(Array.isArray(e)){if(n=e.length,n!==t.length)return!1;for(o=n;o--!==0;)if(!kt(e[o],t[o]))return!1;return!0}if(r=Object.keys(e),n=r.length,n!==Object.keys(t).length)return!1;for(o=n;o--!==0;)if(!{}.hasOwnProperty.call(t,r[o]))return!1;for(o=n;o--!==0;){const a=r[o];if(!(a==="_owner"&&e.$$typeof)&&!kt(e[a],t[a]))return!1}return!0}return e!==e&&t!==t}function Ho(e){return typeof window>"u"?1:(e.ownerDocument.defaultView||window).devicePixelRatio||1}function Yn(e,t){const n=Ho(e);return Math.round(t*n)/n}function Vt(e){const t=d.useRef(e);return gt(()=>{t.current=e}),t}function hd(e){e===void 0&&(e={});const{placement:t="bottom",strategy:n="absolute",middleware:o=[],platform:r,elements:{reference:a,floating:i}={},transform:c=!0,whileElementsMounted:u,open:l}=e,[f,s]=d.useState({x:0,y:0,strategy:n,placement:t,middlewareData:{},isPositioned:!1}),[p,y]=d.useState(o);kt(p,o)||y(o);const[v,m]=d.useState(null),[x,g]=d.useState(null),b=d.useCallback(R=>{R!==N.current&&(N.current=R,m(R))},[]),M=d.useCallback(R=>{R!==E.current&&(E.current=R,g(R))},[]),k=a||v,C=i||x,N=d.useRef(null),E=d.useRef(null),O=d.useRef(f),j=u!=null,$=Vt(u),z=Vt(r),F=Vt(l),D=d.useCallback(()=>{if(!N.current||!E.current)return;const R={placement:t,strategy:n,middleware:p};z.current&&(R.platform=z.current),dd(N.current,E.current,R).then(H=>{const W={...H,isPositioned:F.current!==!1};I.current&&!kt(O.current,W)&&(O.current=W,Zn.flushSync(()=>{s(W)}))})},[p,t,n,z,F]);gt(()=>{l===!1&&O.current.isPositioned&&(O.current.isPositioned=!1,s(R=>({...R,isPositioned:!1})))},[l]);const I=d.useRef(!1);gt(()=>(I.current=!0,()=>{I.current=!1}),[]),gt(()=>{if(k&&(N.current=k),C&&(E.current=C),k&&C){if($.current)return $.current(k,C,D);D()}},[k,C,D,$,j]);const q=d.useMemo(()=>({reference:N,floating:E,setReference:b,setFloating:M}),[b,M]),S=d.useMemo(()=>({reference:k,floating:C}),[k,C]),T=d.useMemo(()=>{const R={position:n,left:0,top:0};if(!S.floating)return R;const H=Yn(S.floating,f.x),W=Yn(S.floating,f.y);return c?{...R,transform:"translate("+H+"px, "+W+"px)",...Ho(S.floating)>=1.5&&{willChange:"transform"}}:{position:n,left:H,top:W}},[n,c,S.floating,f.x,f.y]);return d.useMemo(()=>({...f,update:D,refs:q,elements:S,floatingStyles:T}),[f,D,q,S,T])}const pd=e=>{function t(n){return{}.hasOwnProperty.call(n,"current")}return{name:"arrow",options:e,fn(n){const{element:o,padding:r}=typeof e=="function"?e(n):e;return o&&t(o)?o.current!=null?Un({element:o.current,padding:r}).fn(n):{}:o?Un({element:o,padding:r}).fn(n):{}}}},yd=(e,t)=>{const n=rd(e);return{name:n.name,fn:n.fn,options:[e,t]}},md=(e,t)=>{const n=ad(e);return{name:n.name,fn:n.fn,options:[e,t]}},gd=(e,t)=>({fn:ld(e).fn,options:[e,t]}),vd=(e,t)=>{const n=sd(e);return{name:n.name,fn:n.fn,options:[e,t]}},xd=(e,t)=>{const n=id(e);return{name:n.name,fn:n.fn,options:[e,t]}},bd=(e,t)=>{const n=cd(e);return{name:n.name,fn:n.fn,options:[e,t]}},wd=(e,t)=>{const n=pd(e);return{name:n.name,fn:n.fn,options:[e,t]}};var kd="Arrow",Bo=d.forwardRef((e,t)=>{const{children:n,width:o=10,height:r=5,...a}=e;return _.jsx(J.svg,{...a,ref:t,width:o,height:r,viewBox:"0 0 30 10",preserveAspectRatio:"none",children:e.asChild?n:_.jsx("polygon",{points:"0,0 30,0 15,10"})})});Bo.displayName=kd;var Md=Bo;function _d(e){const[t,n]=d.useState(void 0);return Ce(()=>{if(e){n({width:e.offsetWidth,height:e.offsetHeight});const o=new ResizeObserver(r=>{if(!Array.isArray(r)||!r.length)return;const a=r[0];let i,c;if("borderBoxSize"in a){const u=a.borderBoxSize,l=Array.isArray(u)?u[0]:u;i=l.inlineSize,c=l.blockSize}else i=e.offsetWidth,c=e.offsetHeight;n({width:i,height:c})});return o.observe(e,{box:"border-box"}),()=>o.unobserve(e)}else n(void 0)},[e]),t}var un="Popper",[Vo,Wo]=Qt(un),[Cd,qo]=Vo(un),Uo=e=>{const{__scopePopper:t,children:n}=e,[o,r]=d.useState(null);return _.jsx(Cd,{scope:t,anchor:o,onAnchorChange:r,children:n})};Uo.displayName=un;var Yo="PopperAnchor",Xo=d.forwardRef((e,t)=>{const{__scopePopper:n,virtualRef:o,...r}=e,a=qo(Yo,n),i=d.useRef(null),c=de(t,i),u=d.useRef(null);return d.useEffect(()=>{const l=u.current;u.current=(o==null?void 0:o.current)||i.current,l!==u.current&&a.onAnchorChange(u.current)}),o?null:_.jsx(J.div,{...r,ref:c})});Xo.displayName=Yo;var fn="PopperContent",[Ed,Nd]=Vo(fn),Go=d.forwardRef((e,t)=>{var ge,L,ve,Se,Re,xe;const{__scopePopper:n,side:o="bottom",sideOffset:r=0,align:a="center",alignOffset:i=0,arrowPadding:c=0,avoidCollisions:u=!0,collisionBoundary:l=[],collisionPadding:f=0,sticky:s="partial",hideWhenDetached:p=!1,updatePositionStrategy:y="optimized",onPlaced:v,...m}=e,x=qo(fn,n),[g,b]=d.useState(null),M=de(t,Ae=>b(Ae)),[k,C]=d.useState(null),N=_d(k),E=(N==null?void 0:N.width)??0,O=(N==null?void 0:N.height)??0,j=o+(a!=="center"?"-"+a:""),$=typeof f=="number"?f:{top:0,right:0,bottom:0,left:0,...f},z=Array.isArray(l)?l:[l],F=z.length>0,D={padding:$,boundary:z.filter(Rd),altBoundary:F},{refs:I,floatingStyles:q,placement:S,isPositioned:T,middlewareData:R}=hd({strategy:"fixed",placement:j,whileElementsMounted:(...Ae)=>od(...Ae,{animationFrame:y==="always"}),elements:{reference:x.anchor},middleware:[yd({mainAxis:r+O,alignmentAxis:i}),u&&md({mainAxis:!0,crossAxis:!1,limiter:s==="partial"?gd():void 0,...D}),u&&vd({...D}),xd({...D,apply:({elements:Ae,rects:Ie,availableWidth:Tt,availableHeight:nt})=>{const{width:Te,height:ot}=Ie.reference,Z=Ae.floating.style;Z.setProperty("--radix-popper-available-width",`${Tt}px`),Z.setProperty("--radix-popper-available-height",`${nt}px`),Z.setProperty("--radix-popper-anchor-width",`${Te}px`),Z.setProperty("--radix-popper-anchor-height",`${ot}px`)}}),k&&wd({element:k,padding:c}),Ad({arrowWidth:E,arrowHeight:O}),p&&bd({strategy:"referenceHidden",...D})]}),[H,W]=Qo(S),re=Ue(v);Ce(()=>{T&&(re==null||re())},[T,re]);const Le=(ge=R.arrow)==null?void 0:ge.x,P=(L=R.arrow)==null?void 0:L.y,V=((ve=R.arrow)==null?void 0:ve.centerOffset)!==0,[B,G]=d.useState();return Ce(()=>{g&&G(window.getComputedStyle(g).zIndex)},[g]),_.jsx("div",{ref:I.setFloating,"data-radix-popper-content-wrapper":"",style:{...q,transform:T?q.transform:"translate(0, -200%)",minWidth:"max-content",zIndex:B,"--radix-popper-transform-origin":[(Se=R.transformOrigin)==null?void 0:Se.x,(Re=R.transformOrigin)==null?void 0:Re.y].join(" "),...((xe=R.hide)==null?void 0:xe.referenceHidden)&&{visibility:"hidden",pointerEvents:"none"}},dir:e.dir,children:_.jsx(Ed,{scope:n,placedSide:H,onArrowChange:C,arrowX:Le,arrowY:P,shouldHideArrow:V,children:_.jsx(J.div,{"data-side":H,"data-align":W,...m,ref:M,style:{...m.style,animation:T?void 0:"none"}})})})});Go.displayName=fn;var Zo="PopperArrow",Sd={top:"bottom",right:"left",bottom:"top",left:"right"},Ko=d.forwardRef(function(t,n){const{__scopePopper:o,...r}=t,a=Nd(Zo,o),i=Sd[a.placedSide];return _.jsx("span",{ref:a.onArrowChange,style:{position:"absolute",left:a.arrowX,top:a.arrowY,[i]:0,transformOrigin:{top:"",right:"0 0",bottom:"center 0",left:"100% 0"}[a.placedSide],transform:{top:"translateY(100%)",right:"translateY(50%) rotate(90deg) translateX(-50%)",bottom:"rotate(180deg)",left:"translateY(50%) rotate(-90deg) translateX(50%)"}[a.placedSide],visibility:a.shouldHideArrow?"hidden":void 0},children:_.jsx(Md,{...r,ref:n,style:{...r.style,display:"block"}})})});Ko.displayName=Zo;function Rd(e){return e!==null}var Ad=e=>({name:"transformOrigin",options:e,fn(t){var x,g,b;const{placement:n,rects:o,middlewareData:r}=t,i=((x=r.arrow)==null?void 0:x.centerOffset)!==0,c=i?0:e.arrowWidth,u=i?0:e.arrowHeight,[l,f]=Qo(n),s={start:"0%",center:"50%",end:"100%"}[f],p=(((g=r.arrow)==null?void 0:g.x)??0)+c/2,y=(((b=r.arrow)==null?void 0:b.y)??0)+u/2;let v="",m="";return l==="bottom"?(v=i?s:`${p}px`,m=`${-u}px`):l==="top"?(v=i?s:`${p}px`,m=`${o.floating.height+u}px`):l==="right"?(v=`${-u}px`,m=i?s:`${y}px`):l==="left"&&(v=`${o.floating.width+u}px`,m=i?s:`${y}px`),{data:{x:v,y:m}}}});function Qo(e){const[t,n="center"]=e.split("-");return[t,n]}var Td=Uo,Pd=Xo,Od=Go,Dd=Ko,$d=Object.freeze({position:"absolute",border:0,width:1,height:1,padding:0,margin:-1,overflow:"hidden",clip:"rect(0, 0, 0, 0)",whiteSpace:"nowrap",wordWrap:"normal"}),Ld="VisuallyHidden",Jo=d.forwardRef((e,t)=>_.jsx(J.span,{...e,ref:t,style:{...$d,...e.style}}));Jo.displayName=Ld;var Id=Jo,[Rt]=Qt("Tooltip",[Wo]),At=Wo(),er="TooltipProvider",jd=700,Zt="tooltip.open",[zd,hn]=Rt(er),tr=e=>{const{__scopeTooltip:t,delayDuration:n=jd,skipDelayDuration:o=300,disableHoverableContent:r=!1,children:a}=e,i=d.useRef(!0),c=d.useRef(!1),u=d.useRef(0);return d.useEffect(()=>{const l=u.current;return()=>window.clearTimeout(l)},[]),_.jsx(zd,{scope:t,isOpenDelayedRef:i,delayDuration:n,onOpen:d.useCallback(()=>{window.clearTimeout(u.current),i.current=!1},[]),onClose:d.useCallback(()=>{window.clearTimeout(u.current),u.current=window.setTimeout(()=>i.current=!0,o)},[o]),isPointerInTransitRef:c,onPointerInTransitChange:d.useCallback(l=>{c.current=l},[]),disableHoverableContent:r,children:a})};tr.displayName=er;var Je="Tooltip",[Fd,tt]=Rt(Je),nr=e=>{const{__scopeTooltip:t,children:n,open:o,defaultOpen:r,onOpenChange:a,disableHoverableContent:i,delayDuration:c}=e,u=hn(Je,e.__scopeTooltip),l=At(t),[f,s]=d.useState(null),p=pt(),y=d.useRef(0),v=i??u.disableHoverableContent,m=c??u.delayDuration,x=d.useRef(!1),[g,b]=Jn({prop:o,defaultProp:r??!1,onChange:E=>{E?(u.onOpen(),document.dispatchEvent(new CustomEvent(Zt))):u.onClose(),a==null||a(E)},caller:Je}),M=d.useMemo(()=>g?x.current?"delayed-open":"instant-open":"closed",[g]),k=d.useCallback(()=>{window.clearTimeout(y.current),y.current=0,x.current=!1,b(!0)},[b]),C=d.useCallback(()=>{window.clearTimeout(y.current),y.current=0,b(!1)},[b]),N=d.useCallback(()=>{window.clearTimeout(y.current),y.current=window.setTimeout(()=>{x.current=!0,b(!0),y.current=0},m)},[m,b]);return d.useEffect(()=>()=>{y.current&&(window.clearTimeout(y.current),y.current=0)},[]),_.jsx(Td,{...l,children:_.jsx(Fd,{scope:t,contentId:p,open:g,stateAttribute:M,trigger:f,onTriggerChange:s,onTriggerEnter:d.useCallback(()=>{u.isOpenDelayedRef.current?N():k()},[u.isOpenDelayedRef,N,k]),onTriggerLeave:d.useCallback(()=>{v?C():(window.clearTimeout(y.current),y.current=0)},[C,v]),onOpen:k,onClose:C,disableHoverableContent:v,children:n})})};nr.displayName=Je;var Kt="TooltipTrigger",or=d.forwardRef((e,t)=>{const{__scopeTooltip:n,...o}=e,r=tt(Kt,n),a=hn(Kt,n),i=At(n),c=d.useRef(null),u=de(t,c,r.onTriggerChange),l=d.useRef(!1),f=d.useRef(!1),s=d.useCallback(()=>l.current=!1,[]);return d.useEffect(()=>()=>document.removeEventListener("pointerup",s),[s]),_.jsx(Pd,{asChild:!0,...i,children:_.jsx(J.button,{"aria-describedby":r.open?r.contentId:void 0,"data-state":r.stateAttribute,...o,ref:u,onPointerMove:Q(e.onPointerMove,p=>{p.pointerType!=="touch"&&!f.current&&!a.isPointerInTransitRef.current&&(r.onTriggerEnter(),f.current=!0)}),onPointerLeave:Q(e.onPointerLeave,()=>{r.onTriggerLeave(),f.current=!1}),onPointerDown:Q(e.onPointerDown,()=>{r.open&&r.onClose(),l.current=!0,document.addEventListener("pointerup",s,{once:!0})}),onFocus:Q(e.onFocus,()=>{l.current||r.onOpen()}),onBlur:Q(e.onBlur,r.onClose),onClick:Q(e.onClick,r.onClose)})})});or.displayName=Kt;var pn="TooltipPortal",[Hd,Bd]=Rt(pn,{forceMount:void 0}),rr=e=>{const{__scopeTooltip:t,forceMount:n,children:o,container:r}=e,a=tt(pn,t);return _.jsx(Hd,{scope:t,forceMount:n,children:_.jsx(Ge,{present:n||a.open,children:_.jsx(en,{asChild:!0,container:r,children:o})})})};rr.displayName=pn;var Xe="TooltipContent",ar=d.forwardRef((e,t)=>{const n=Bd(Xe,e.__scopeTooltip),{forceMount:o=n.forceMount,side:r="top",...a}=e,i=tt(Xe,e.__scopeTooltip);return _.jsx(Ge,{present:o||i.open,children:i.disableHoverableContent?_.jsx(sr,{side:r,...a,ref:t}):_.jsx(Vd,{side:r,...a,ref:t})})}),Vd=d.forwardRef((e,t)=>{const n=tt(Xe,e.__scopeTooltip),o=hn(Xe,e.__scopeTooltip),r=d.useRef(null),a=de(t,r),[i,c]=d.useState(null),{trigger:u,onClose:l}=n,f=r.current,{onPointerInTransitChange:s}=o,p=d.useCallback(()=>{c(null),s(!1)},[s]),y=d.useCallback((v,m)=>{const x=v.currentTarget,g={x:v.clientX,y:v.clientY},b=Xd(g,x.getBoundingClientRect()),M=Gd(g,b),k=Zd(m.getBoundingClientRect()),C=Qd([...M,...k]);c(C),s(!0)},[s]);return d.useEffect(()=>()=>p(),[p]),d.useEffect(()=>{if(u&&f){const v=x=>y(x,f),m=x=>y(x,u);return u.addEventListener("pointerleave",v),f.addEventListener("pointerleave",m),()=>{u.removeEventListener("pointerleave",v),f.removeEventListener("pointerleave",m)}}},[u,f,y,p]),d.useEffect(()=>{if(i){const v=m=>{const x=m.target,g={x:m.clientX,y:m.clientY},b=(u==null?void 0:u.contains(x))||(f==null?void 0:f.contains(x)),M=!Kd(g,i);b?p():M&&(p(),l())};return document.addEventListener("pointermove",v),()=>document.removeEventListener("pointermove",v)}},[u,f,i,l,p]),_.jsx(sr,{...e,ref:a})}),[Wd,qd]=Rt(Je,{isInside:!1}),Ud=Zi("TooltipContent"),sr=d.forwardRef((e,t)=>{const{__scopeTooltip:n,children:o,"aria-label":r,onEscapeKeyDown:a,onPointerDownOutside:i,...c}=e,u=tt(Xe,n),l=At(n),{onClose:f}=u;return d.useEffect(()=>(document.addEventListener(Zt,f),()=>document.removeEventListener(Zt,f)),[f]),d.useEffect(()=>{if(u.trigger){const s=p=>{const y=p.target;y!=null&&y.contains(u.trigger)&&f()};return window.addEventListener("scroll",s,{capture:!0}),()=>window.removeEventListener("scroll",s,{capture:!0})}},[u.trigger,f]),_.jsx(Jt,{asChild:!0,disableOutsidePointerEvents:!1,onEscapeKeyDown:a,onPointerDownOutside:i,onFocusOutside:s=>s.preventDefault(),onDismiss:f,children:_.jsxs(Od,{"data-state":u.stateAttribute,...l,...c,ref:t,style:{...c.style,"--radix-tooltip-content-transform-origin":"var(--radix-popper-transform-origin)","--radix-tooltip-content-available-width":"var(--radix-popper-available-width)","--radix-tooltip-content-available-height":"var(--radix-popper-available-height)","--radix-tooltip-trigger-width":"var(--radix-popper-anchor-width)","--radix-tooltip-trigger-height":"var(--radix-popper-anchor-height)"},children:[_.jsx(Ud,{children:o}),_.jsx(Wd,{scope:n,isInside:!0,children:_.jsx(Id,{id:u.contentId,role:"tooltip",children:r||o})})]})})});ar.displayName=Xe;var ir="TooltipArrow",Yd=d.forwardRef((e,t)=>{const{__scopeTooltip:n,...o}=e,r=At(n);return qd(ir,n).isInside?null:_.jsx(Dd,{...r,...o,ref:t})});Yd.displayName=ir;function Xd(e,t){const n=Math.abs(t.top-e.y),o=Math.abs(t.bottom-e.y),r=Math.abs(t.right-e.x),a=Math.abs(t.left-e.x);switch(Math.min(n,o,r,a)){case a:return"left";case r:return"right";case n:return"top";case o:return"bottom";default:throw new Error("unreachable")}}function Gd(e,t,n=5){const o=[];switch(t){case"top":o.push({x:e.x-n,y:e.y+n},{x:e.x+n,y:e.y+n});break;case"bottom":o.push({x:e.x-n,y:e.y-n},{x:e.x+n,y:e.y-n});break;case"left":o.push({x:e.x+n,y:e.y-n},{x:e.x+n,y:e.y+n});break;case"right":o.push({x:e.x-n,y:e.y-n},{x:e.x-n,y:e.y+n});break}return o}function Zd(e){const{top:t,right:n,bottom:o,left:r}=e;return[{x:r,y:t},{x:n,y:t},{x:n,y:o},{x:r,y:o}]}function Kd(e,t){const{x:n,y:o}=e;let r=!1;for(let a=0,i=t.length-1;a<t.length;i=a++){const c=t[a],u=t[i],l=c.x,f=c.y,s=u.x,p=u.y;f>o!=p>o&&n<(s-l)*(o-f)/(p-f)+l&&(r=!r)}return r}function Qd(e){const t=e.slice();return t.sort((n,o)=>n.x<o.x?-1:n.x>o.x?1:n.y<o.y?-1:n.y>o.y?1:0),Jd(t)}function Jd(e){if(e.length<=1)return e.slice();const t=[];for(let o=0;o<e.length;o++){const r=e[o];for(;t.length>=2;){const a=t[t.length-1],i=t[t.length-2];if((a.x-i.x)*(r.y-i.y)>=(a.y-i.y)*(r.x-i.x))t.pop();else break}t.push(r)}t.pop();const n=[];for(let o=e.length-1;o>=0;o--){const r=e[o];for(;n.length>=2;){const a=n[n.length-1],i=n[n.length-2];if((a.x-i.x)*(r.y-i.y)>=(a.y-i.y)*(r.x-i.x))n.pop();else break}n.push(r)}return n.pop(),t.length===1&&n.length===1&&t[0].x===n[0].x&&t[0].y===n[0].y?t:t.concat(n)}var c0=tr,l0=nr,d0=or,u0=rr,f0=ar;export{s1 as $,ru as A,yu as B,wu as C,Tu as D,Ou as E,Du as F,Lu as G,Iu as H,ju as I,i0 as J,Fu as K,zu as L,Hu as M,Bu as N,Vu as O,r0 as P,f0 as Q,Wu as R,qu as S,Uu as T,s0 as U,Yu as V,Xu as W,Gu as X,Zu as Y,Qu as Z,Ku as _,au as a,lf as a$,Ju as a0,e1 as a1,n1 as a2,t1 as a3,o1 as a4,r1 as a5,a1 as a6,i1 as a7,u1 as a8,c1 as a9,L1 as aA,I1 as aB,j1 as aC,z1 as aD,F1 as aE,H1 as aF,B1 as aG,W1 as aH,V1 as aI,q1 as aJ,U1 as aK,X1 as aL,Y1 as aM,G1 as aN,o0 as aO,K1 as aP,Z1 as aQ,Q1 as aR,J1 as aS,ef as aT,tf as aU,nf as aV,of as aW,rf as aX,sf as aY,af as aZ,cf as a_,l1 as aa,d1 as ab,f1 as ac,h1 as ad,p1 as ae,y1 as af,m1 as ag,g1 as ah,v1 as ai,x1 as aj,k1 as ak,b1 as al,w1 as am,M1 as an,_1 as ao,C1 as ap,E1 as aq,N1 as ar,S1 as as,R1 as at,A1 as au,T1 as av,D1 as aw,P1 as ax,O1 as ay,$1 as az,iu as b,df as b0,n0 as b1,u0 as b2,uf as b3,c0 as b4,ff as b5,hf as b6,t0 as b7,l0 as b8,pf as b9,zf as bA,Ff as bB,Hf as bC,d0 as bD,Bf as bE,Vf as bF,Wf as bG,qf as bH,Uf as bI,Xf as bJ,Yf as bK,Gf as bL,Zf as bM,Kf as bN,Qf as bO,Jf as bP,nu as bQ,yf as ba,mf as bb,gf as bc,vf as bd,bf as be,xf as bf,wf as bg,kf as bh,Mf as bi,_f as bj,Cf as bk,Nf as bl,Ef as bm,Rf as bn,Sf as bo,Af as bp,Tf as bq,Pf as br,Of as bs,Df as bt,$f as bu,a0 as bv,ou as bw,Lf as bx,If as by,jf as bz,su as c,lu as d,cu as e,du as f,fu as g,uu as h,pu as i,hu as j,mu as k,gu as l,vu as m,xu as n,bu as o,ku as p,Mu as q,_u as r,Cu as s,Eu as t,Nu as u,Su as v,Ru as w,$u as x,Au as y,Pu as z};
