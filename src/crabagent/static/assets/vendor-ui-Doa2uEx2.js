import{R as b,b as Xn,e as d,j as _,a as Zn,r as Gn}from"./vendor-react-D_jXHvLo.js";function gr(e){if(typeof document>"u")return;let t=document.head||document.getElementsByTagName("head")[0],n=document.createElement("style");n.type="text/css",t.appendChild(n),n.styleSheet?n.styleSheet.cssText=e:n.appendChild(document.createTextNode(e))}const xr=e=>{switch(e){case"success":return wr;case"info":return _r;case"warning":return Mr;case"error":return Cr;default:return null}},kr=Array(12).fill(0),br=({visible:e,className:t})=>b.createElement("div",{className:["sonner-loading-wrapper",t].filter(Boolean).join(" "),"data-visible":e},b.createElement("div",{className:"sonner-spinner"},kr.map((n,o)=>b.createElement("div",{className:"sonner-loading-bar",key:`spinner-bar-${o}`})))),wr=b.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 20 20",fill:"currentColor",height:"20",width:"20"},b.createElement("path",{fillRule:"evenodd",d:"M10 18a8 8 0 100-16 8 8 0 000 16zm3.857-9.809a.75.75 0 00-1.214-.882l-3.483 4.79-1.88-1.88a.75.75 0 10-1.06 1.061l2.5 2.5a.75.75 0 001.137-.089l4-5.5z",clipRule:"evenodd"})),Mr=b.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 24 24",fill:"currentColor",height:"20",width:"20"},b.createElement("path",{fillRule:"evenodd",d:"M9.401 3.003c1.155-2 4.043-2 5.197 0l7.355 12.748c1.154 2-.29 4.5-2.599 4.5H4.645c-2.309 0-3.752-2.5-2.598-4.5L9.4 3.003zM12 8.25a.75.75 0 01.75.75v3.75a.75.75 0 01-1.5 0V9a.75.75 0 01.75-.75zm0 8.25a.75.75 0 100-1.5.75.75 0 000 1.5z",clipRule:"evenodd"})),_r=b.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 20 20",fill:"currentColor",height:"20",width:"20"},b.createElement("path",{fillRule:"evenodd",d:"M18 10a8 8 0 11-16 0 8 8 0 0116 0zm-7-4a1 1 0 11-2 0 1 1 0 012 0zM9 9a.75.75 0 000 1.5h.253a.25.25 0 01.244.304l-.459 2.066A1.75 1.75 0 0010.747 15H11a.75.75 0 000-1.5h-.253a.25.25 0 01-.244-.304l.459-2.066A1.75 1.75 0 009.253 9H9z",clipRule:"evenodd"})),Cr=b.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",viewBox:"0 0 20 20",fill:"currentColor",height:"20",width:"20"},b.createElement("path",{fillRule:"evenodd",d:"M18 10a8 8 0 11-16 0 8 8 0 0116 0zm-8-5a.75.75 0 01.75.75v4.5a.75.75 0 01-1.5 0v-4.5A.75.75 0 0110 5zm0 10a1 1 0 100-2 1 1 0 000 2z",clipRule:"evenodd"})),Er=b.createElement("svg",{xmlns:"http://www.w3.org/2000/svg",width:"12",height:"12",viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:"1.5",strokeLinecap:"round",strokeLinejoin:"round"},b.createElement("line",{x1:"18",y1:"6",x2:"6",y2:"18"}),b.createElement("line",{x1:"6",y1:"6",x2:"18",y2:"18"})),Nr=()=>{const[e,t]=b.useState(document.hidden);return b.useEffect(()=>{const n=()=>{t(document.hidden)};return document.addEventListener("visibilitychange",n),()=>window.removeEventListener("visibilitychange",n)},[]),e};let qt=1;class Sr{constructor(){this.subscribe=t=>(this.subscribers.push(t),()=>{const n=this.subscribers.indexOf(t);this.subscribers.splice(n,1)}),this.publish=t=>{this.subscribers.forEach(n=>n(t))},this.addToast=t=>{this.publish(t),this.toasts=[...this.toasts,t]},this.create=t=>{var n;const{message:o,...r}=t,a=typeof(t==null?void 0:t.id)=="number"||((n=t.id)==null?void 0:n.length)>0?t.id:qt++,i=this.toasts.find(u=>u.id===a),c=t.dismissible===void 0?!0:t.dismissible;return this.dismissedToasts.has(a)&&this.dismissedToasts.delete(a),i?this.toasts=this.toasts.map(u=>u.id===a?(this.publish({...u,...t,id:a,title:o}),{...u,...t,id:a,dismissible:c,title:o}):u):this.addToast({title:o,...r,dismissible:c,id:a}),a},this.dismiss=t=>(t?(this.dismissedToasts.add(t),requestAnimationFrame(()=>this.subscribers.forEach(n=>n({id:t,dismiss:!0})))):this.toasts.forEach(n=>{this.subscribers.forEach(o=>o({id:n.id,dismiss:!0}))}),t),this.message=(t,n)=>this.create({...n,message:t}),this.error=(t,n)=>this.create({...n,message:t,type:"error"}),this.success=(t,n)=>this.create({...n,type:"success",message:t}),this.info=(t,n)=>this.create({...n,type:"info",message:t}),this.warning=(t,n)=>this.create({...n,type:"warning",message:t}),this.loading=(t,n)=>this.create({...n,type:"loading",message:t}),this.promise=(t,n)=>{if(!n)return;let o;n.loading!==void 0&&(o=this.create({...n,promise:t,type:"loading",message:n.loading,description:typeof n.description!="function"?n.description:void 0}));const r=Promise.resolve(t instanceof Function?t():t);let a=o!==void 0,i;const c=r.then(async l=>{if(i=["resolve",l],b.isValidElement(l))a=!1,this.create({id:o,type:"default",message:l});else if(Rr(l)&&!l.ok){a=!1;const s=typeof n.error=="function"?await n.error(`HTTP error! status: ${l.status}`):n.error,p=typeof n.description=="function"?await n.description(`HTTP error! status: ${l.status}`):n.description,g=typeof s=="object"&&!b.isValidElement(s)?s:{message:s};this.create({id:o,type:"error",description:p,...g})}else if(l instanceof Error){a=!1;const s=typeof n.error=="function"?await n.error(l):n.error,p=typeof n.description=="function"?await n.description(l):n.description,g=typeof s=="object"&&!b.isValidElement(s)?s:{message:s};this.create({id:o,type:"error",description:p,...g})}else if(n.success!==void 0){a=!1;const s=typeof n.success=="function"?await n.success(l):n.success,p=typeof n.description=="function"?await n.description(l):n.description,g=typeof s=="object"&&!b.isValidElement(s)?s:{message:s};this.create({id:o,type:"success",description:p,...g})}}).catch(async l=>{if(i=["reject",l],n.error!==void 0){a=!1;const h=typeof n.error=="function"?await n.error(l):n.error,s=typeof n.description=="function"?await n.description(l):n.description,y=typeof h=="object"&&!b.isValidElement(h)?h:{message:h};this.create({id:o,type:"error",description:s,...y})}}).finally(()=>{a&&(this.dismiss(o),o=void 0),n.finally==null||n.finally.call(n)}),u=()=>new Promise((l,h)=>c.then(()=>i[0]==="reject"?h(i[1]):l(i[1])).catch(h));return typeof o!="string"&&typeof o!="number"?{unwrap:u}:Object.assign(o,{unwrap:u})},this.custom=(t,n)=>{const o=(n==null?void 0:n.id)||qt++;return this.create({jsx:t(o),id:o,...n}),o},this.getActiveToasts=()=>this.toasts.filter(t=>!this.dismissedToasts.has(t.id)),this.subscribers=[],this.toasts=[],this.dismissedToasts=new Set}}const K=new Sr,Ar=(e,t)=>{const n=(t==null?void 0:t.id)||qt++;return K.addToast({title:e,...t,id:n}),n},Rr=e=>e&&typeof e=="object"&&"ok"in e&&typeof e.ok=="boolean"&&"status"in e&&typeof e.status=="number",Tr=Ar,Pr=()=>K.toasts,$r=()=>K.getActiveToasts(),I1=Object.assign(Tr,{success:K.success,info:K.info,warning:K.warning,error:K.error,custom:K.custom,message:K.message,promise:K.promise,dismiss:K.dismiss,loading:K.loading},{getHistory:Pr,getToasts:$r});gr("[data-sonner-toaster][dir=ltr],html[dir=ltr]{--toast-icon-margin-start:-3px;--toast-icon-margin-end:4px;--toast-svg-margin-start:-1px;--toast-svg-margin-end:0px;--toast-button-margin-start:auto;--toast-button-margin-end:0;--toast-close-button-start:0;--toast-close-button-end:unset;--toast-close-button-transform:translate(-35%, -35%)}[data-sonner-toaster][dir=rtl],html[dir=rtl]{--toast-icon-margin-start:4px;--toast-icon-margin-end:-3px;--toast-svg-margin-start:0px;--toast-svg-margin-end:-1px;--toast-button-margin-start:0;--toast-button-margin-end:auto;--toast-close-button-start:unset;--toast-close-button-end:0;--toast-close-button-transform:translate(35%, -35%)}[data-sonner-toaster]{position:fixed;width:var(--width);font-family:ui-sans-serif,system-ui,-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,Helvetica Neue,Arial,Noto Sans,sans-serif,Apple Color Emoji,Segoe UI Emoji,Segoe UI Symbol,Noto Color Emoji;--gray1:hsl(0, 0%, 99%);--gray2:hsl(0, 0%, 97.3%);--gray3:hsl(0, 0%, 95.1%);--gray4:hsl(0, 0%, 93%);--gray5:hsl(0, 0%, 90.9%);--gray6:hsl(0, 0%, 88.7%);--gray7:hsl(0, 0%, 85.8%);--gray8:hsl(0, 0%, 78%);--gray9:hsl(0, 0%, 56.1%);--gray10:hsl(0, 0%, 52.3%);--gray11:hsl(0, 0%, 43.5%);--gray12:hsl(0, 0%, 9%);--border-radius:8px;box-sizing:border-box;padding:0;margin:0;list-style:none;outline:0;z-index:999999999;transition:transform .4s ease}@media (hover:none) and (pointer:coarse){[data-sonner-toaster][data-lifted=true]{transform:none}}[data-sonner-toaster][data-x-position=right]{right:var(--offset-right)}[data-sonner-toaster][data-x-position=left]{left:var(--offset-left)}[data-sonner-toaster][data-x-position=center]{left:50%;transform:translateX(-50%)}[data-sonner-toaster][data-y-position=top]{top:var(--offset-top)}[data-sonner-toaster][data-y-position=bottom]{bottom:var(--offset-bottom)}[data-sonner-toast]{--y:translateY(100%);--lift-amount:calc(var(--lift) * var(--gap));z-index:var(--z-index);position:absolute;opacity:0;transform:var(--y);touch-action:none;transition:transform .4s,opacity .4s,height .4s,box-shadow .2s;box-sizing:border-box;outline:0;overflow-wrap:anywhere}[data-sonner-toast][data-styled=true]{padding:16px;background:var(--normal-bg);border:1px solid var(--normal-border);color:var(--normal-text);border-radius:var(--border-radius);box-shadow:0 4px 12px rgba(0,0,0,.1);width:var(--width);font-size:13px;display:flex;align-items:center;gap:6px}[data-sonner-toast]:focus-visible{box-shadow:0 4px 12px rgba(0,0,0,.1),0 0 0 2px rgba(0,0,0,.2)}[data-sonner-toast][data-y-position=top]{top:0;--y:translateY(-100%);--lift:1;--lift-amount:calc(1 * var(--gap))}[data-sonner-toast][data-y-position=bottom]{bottom:0;--y:translateY(100%);--lift:-1;--lift-amount:calc(var(--lift) * var(--gap))}[data-sonner-toast][data-styled=true] [data-description]{font-weight:400;line-height:1.4;color:#3f3f3f}[data-rich-colors=true][data-sonner-toast][data-styled=true] [data-description]{color:inherit}[data-sonner-toaster][data-sonner-theme=dark] [data-description]{color:#e8e8e8}[data-sonner-toast][data-styled=true] [data-title]{font-weight:500;line-height:1.5;color:inherit}[data-sonner-toast][data-styled=true] [data-icon]{display:flex;height:16px;width:16px;position:relative;justify-content:flex-start;align-items:center;flex-shrink:0;margin-left:var(--toast-icon-margin-start);margin-right:var(--toast-icon-margin-end)}[data-sonner-toast][data-promise=true] [data-icon]>svg{opacity:0;transform:scale(.8);transform-origin:center;animation:sonner-fade-in .3s ease forwards}[data-sonner-toast][data-styled=true] [data-icon]>*{flex-shrink:0}[data-sonner-toast][data-styled=true] [data-icon] svg{margin-left:var(--toast-svg-margin-start);margin-right:var(--toast-svg-margin-end)}[data-sonner-toast][data-styled=true] [data-content]{display:flex;flex-direction:column;gap:2px}[data-sonner-toast][data-styled=true] [data-button]{border-radius:4px;padding-left:8px;padding-right:8px;height:24px;font-size:12px;color:var(--normal-bg);background:var(--normal-text);margin-left:var(--toast-button-margin-start);margin-right:var(--toast-button-margin-end);border:none;font-weight:500;cursor:pointer;outline:0;display:flex;align-items:center;flex-shrink:0;transition:opacity .4s,box-shadow .2s}[data-sonner-toast][data-styled=true] [data-button]:focus-visible{box-shadow:0 0 0 2px rgba(0,0,0,.4)}[data-sonner-toast][data-styled=true] [data-button]:first-of-type{margin-left:var(--toast-button-margin-start);margin-right:var(--toast-button-margin-end)}[data-sonner-toast][data-styled=true] [data-cancel]{color:var(--normal-text);background:rgba(0,0,0,.08)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast][data-styled=true] [data-cancel]{background:rgba(255,255,255,.3)}[data-sonner-toast][data-styled=true] [data-close-button]{position:absolute;left:var(--toast-close-button-start);right:var(--toast-close-button-end);top:0;height:20px;width:20px;display:flex;justify-content:center;align-items:center;padding:0;color:var(--gray12);background:var(--normal-bg);border:1px solid var(--gray4);transform:var(--toast-close-button-transform);border-radius:50%;cursor:pointer;z-index:1;transition:opacity .1s,background .2s,border-color .2s}[data-sonner-toast][data-styled=true] [data-close-button]:focus-visible{box-shadow:0 4px 12px rgba(0,0,0,.1),0 0 0 2px rgba(0,0,0,.2)}[data-sonner-toast][data-styled=true] [data-disabled=true]{cursor:not-allowed}[data-sonner-toast][data-styled=true]:hover [data-close-button]:hover{background:var(--gray2);border-color:var(--gray5)}[data-sonner-toast][data-swiping=true]::before{content:'';position:absolute;left:-100%;right:-100%;height:100%;z-index:-1}[data-sonner-toast][data-y-position=top][data-swiping=true]::before{bottom:50%;transform:scaleY(3) translateY(50%)}[data-sonner-toast][data-y-position=bottom][data-swiping=true]::before{top:50%;transform:scaleY(3) translateY(-50%)}[data-sonner-toast][data-swiping=false][data-removed=true]::before{content:'';position:absolute;inset:0;transform:scaleY(2)}[data-sonner-toast][data-expanded=true]::after{content:'';position:absolute;left:0;height:calc(var(--gap) + 1px);bottom:100%;width:100%}[data-sonner-toast][data-mounted=true]{--y:translateY(0);opacity:1}[data-sonner-toast][data-expanded=false][data-front=false]{--scale:var(--toasts-before) * 0.05 + 1;--y:translateY(calc(var(--lift-amount) * var(--toasts-before))) scale(calc(-1 * var(--scale)));height:var(--front-toast-height)}[data-sonner-toast]>*{transition:opacity .4s}[data-sonner-toast][data-x-position=right]{right:0}[data-sonner-toast][data-x-position=left]{left:0}[data-sonner-toast][data-expanded=false][data-front=false][data-styled=true]>*{opacity:0}[data-sonner-toast][data-visible=false]{opacity:0;pointer-events:none}[data-sonner-toast][data-mounted=true][data-expanded=true]{--y:translateY(calc(var(--lift) * var(--offset)));height:var(--initial-height)}[data-sonner-toast][data-removed=true][data-front=true][data-swipe-out=false]{--y:translateY(calc(var(--lift) * -100%));opacity:0}[data-sonner-toast][data-removed=true][data-front=false][data-swipe-out=false][data-expanded=true]{--y:translateY(calc(var(--lift) * var(--offset) + var(--lift) * -100%));opacity:0}[data-sonner-toast][data-removed=true][data-front=false][data-swipe-out=false][data-expanded=false]{--y:translateY(40%);opacity:0;transition:transform .5s,opacity .2s}[data-sonner-toast][data-removed=true][data-front=false]::before{height:calc(var(--initial-height) + 20%)}[data-sonner-toast][data-swiping=true]{transform:var(--y) translateY(var(--swipe-amount-y,0)) translateX(var(--swipe-amount-x,0));transition:none}[data-sonner-toast][data-swiped=true]{user-select:none}[data-sonner-toast][data-swipe-out=true][data-y-position=bottom],[data-sonner-toast][data-swipe-out=true][data-y-position=top]{animation-duration:.2s;animation-timing-function:ease-out;animation-fill-mode:forwards}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=left]{animation-name:swipe-out-left}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=right]{animation-name:swipe-out-right}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=up]{animation-name:swipe-out-up}[data-sonner-toast][data-swipe-out=true][data-swipe-direction=down]{animation-name:swipe-out-down}@keyframes swipe-out-left{from{transform:var(--y) translateX(var(--swipe-amount-x));opacity:1}to{transform:var(--y) translateX(calc(var(--swipe-amount-x) - 100%));opacity:0}}@keyframes swipe-out-right{from{transform:var(--y) translateX(var(--swipe-amount-x));opacity:1}to{transform:var(--y) translateX(calc(var(--swipe-amount-x) + 100%));opacity:0}}@keyframes swipe-out-up{from{transform:var(--y) translateY(var(--swipe-amount-y));opacity:1}to{transform:var(--y) translateY(calc(var(--swipe-amount-y) - 100%));opacity:0}}@keyframes swipe-out-down{from{transform:var(--y) translateY(var(--swipe-amount-y));opacity:1}to{transform:var(--y) translateY(calc(var(--swipe-amount-y) + 100%));opacity:0}}@media (max-width:600px){[data-sonner-toaster]{position:fixed;right:var(--mobile-offset-right);left:var(--mobile-offset-left);width:100%}[data-sonner-toaster][dir=rtl]{left:calc(var(--mobile-offset-left) * -1)}[data-sonner-toaster] [data-sonner-toast]{left:0;right:0;width:calc(100% - var(--mobile-offset-left) * 2)}[data-sonner-toaster][data-x-position=left]{left:var(--mobile-offset-left)}[data-sonner-toaster][data-y-position=bottom]{bottom:var(--mobile-offset-bottom)}[data-sonner-toaster][data-y-position=top]{top:var(--mobile-offset-top)}[data-sonner-toaster][data-x-position=center]{left:var(--mobile-offset-left);right:var(--mobile-offset-right);transform:none}}[data-sonner-toaster][data-sonner-theme=light]{--normal-bg:#fff;--normal-border:var(--gray4);--normal-text:var(--gray12);--success-bg:hsl(143, 85%, 96%);--success-border:hsl(145, 92%, 87%);--success-text:hsl(140, 100%, 27%);--info-bg:hsl(208, 100%, 97%);--info-border:hsl(221, 91%, 93%);--info-text:hsl(210, 92%, 45%);--warning-bg:hsl(49, 100%, 97%);--warning-border:hsl(49, 91%, 84%);--warning-text:hsl(31, 92%, 45%);--error-bg:hsl(359, 100%, 97%);--error-border:hsl(359, 100%, 94%);--error-text:hsl(360, 100%, 45%)}[data-sonner-toaster][data-sonner-theme=light] [data-sonner-toast][data-invert=true]{--normal-bg:#000;--normal-border:hsl(0, 0%, 20%);--normal-text:var(--gray1)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast][data-invert=true]{--normal-bg:#fff;--normal-border:var(--gray3);--normal-text:var(--gray12)}[data-sonner-toaster][data-sonner-theme=dark]{--normal-bg:#000;--normal-bg-hover:hsl(0, 0%, 12%);--normal-border:hsl(0, 0%, 20%);--normal-border-hover:hsl(0, 0%, 25%);--normal-text:var(--gray1);--success-bg:hsl(150, 100%, 6%);--success-border:hsl(147, 100%, 12%);--success-text:hsl(150, 86%, 65%);--info-bg:hsl(215, 100%, 6%);--info-border:hsl(223, 43%, 17%);--info-text:hsl(216, 87%, 65%);--warning-bg:hsl(64, 100%, 6%);--warning-border:hsl(60, 100%, 9%);--warning-text:hsl(46, 87%, 65%);--error-bg:hsl(358, 76%, 10%);--error-border:hsl(357, 89%, 16%);--error-text:hsl(358, 100%, 81%)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast] [data-close-button]{background:var(--normal-bg);border-color:var(--normal-border);color:var(--normal-text)}[data-sonner-toaster][data-sonner-theme=dark] [data-sonner-toast] [data-close-button]:hover{background:var(--normal-bg-hover);border-color:var(--normal-border-hover)}[data-rich-colors=true][data-sonner-toast][data-type=success]{background:var(--success-bg);border-color:var(--success-border);color:var(--success-text)}[data-rich-colors=true][data-sonner-toast][data-type=success] [data-close-button]{background:var(--success-bg);border-color:var(--success-border);color:var(--success-text)}[data-rich-colors=true][data-sonner-toast][data-type=info]{background:var(--info-bg);border-color:var(--info-border);color:var(--info-text)}[data-rich-colors=true][data-sonner-toast][data-type=info] [data-close-button]{background:var(--info-bg);border-color:var(--info-border);color:var(--info-text)}[data-rich-colors=true][data-sonner-toast][data-type=warning]{background:var(--warning-bg);border-color:var(--warning-border);color:var(--warning-text)}[data-rich-colors=true][data-sonner-toast][data-type=warning] [data-close-button]{background:var(--warning-bg);border-color:var(--warning-border);color:var(--warning-text)}[data-rich-colors=true][data-sonner-toast][data-type=error]{background:var(--error-bg);border-color:var(--error-border);color:var(--error-text)}[data-rich-colors=true][data-sonner-toast][data-type=error] [data-close-button]{background:var(--error-bg);border-color:var(--error-border);color:var(--error-text)}.sonner-loading-wrapper{--size:16px;height:var(--size);width:var(--size);position:absolute;inset:0;z-index:10}.sonner-loading-wrapper[data-visible=false]{transform-origin:center;animation:sonner-fade-out .2s ease forwards}.sonner-spinner{position:relative;top:50%;left:50%;height:var(--size);width:var(--size)}.sonner-loading-bar{animation:sonner-spin 1.2s linear infinite;background:var(--gray11);border-radius:6px;height:8%;left:-10%;position:absolute;top:-3.9%;width:24%}.sonner-loading-bar:first-child{animation-delay:-1.2s;transform:rotate(.0001deg) translate(146%)}.sonner-loading-bar:nth-child(2){animation-delay:-1.1s;transform:rotate(30deg) translate(146%)}.sonner-loading-bar:nth-child(3){animation-delay:-1s;transform:rotate(60deg) translate(146%)}.sonner-loading-bar:nth-child(4){animation-delay:-.9s;transform:rotate(90deg) translate(146%)}.sonner-loading-bar:nth-child(5){animation-delay:-.8s;transform:rotate(120deg) translate(146%)}.sonner-loading-bar:nth-child(6){animation-delay:-.7s;transform:rotate(150deg) translate(146%)}.sonner-loading-bar:nth-child(7){animation-delay:-.6s;transform:rotate(180deg) translate(146%)}.sonner-loading-bar:nth-child(8){animation-delay:-.5s;transform:rotate(210deg) translate(146%)}.sonner-loading-bar:nth-child(9){animation-delay:-.4s;transform:rotate(240deg) translate(146%)}.sonner-loading-bar:nth-child(10){animation-delay:-.3s;transform:rotate(270deg) translate(146%)}.sonner-loading-bar:nth-child(11){animation-delay:-.2s;transform:rotate(300deg) translate(146%)}.sonner-loading-bar:nth-child(12){animation-delay:-.1s;transform:rotate(330deg) translate(146%)}@keyframes sonner-fade-in{0%{opacity:0;transform:scale(.8)}100%{opacity:1;transform:scale(1)}}@keyframes sonner-fade-out{0%{opacity:1;transform:scale(1)}100%{opacity:0;transform:scale(.8)}}@keyframes sonner-spin{0%{opacity:1}100%{opacity:.15}}@media (prefers-reduced-motion){.sonner-loading-bar,[data-sonner-toast],[data-sonner-toast]>*{transition:none!important;animation:none!important}}.sonner-loader{position:absolute;top:50%;left:50%;transform:translate(-50%,-50%);transform-origin:center;transition:opacity .2s,transform .2s}.sonner-loader[data-visible=false]{opacity:0;transform:scale(.8) translate(-50%,-50%)}");function it(e){return e.label!==void 0}const Or=3,Dr="24px",Lr="16px",wn=4e3,jr=356,zr=14,Ir=45,Hr=200;function fe(...e){return e.filter(Boolean).join(" ")}function Fr(e){const[t,n]=e.split("-"),o=[];return t&&o.push(t),n&&o.push(n),o}const Vr=e=>{var t,n,o,r,a,i,c,u,l;const{invert:h,toast:s,unstyled:p,interacting:y,setHeights:g,visibleToasts:m,heights:x,index:v,toasts:k,expanded:M,removeToast:w,defaultRichColors:C,closeButton:N,style:E,cancelButtonStyle:$,actionButtonStyle:z,className:D="",descriptionClassName:I="",duration:H,position:O,gap:j,expandByDefault:W,classNames:S,icons:T,closeButtonAriaLabel:A="Close toast"}=e,[F,q]=b.useState(null),[re,Le]=b.useState(null),[P,B]=b.useState(!1),[V,Z]=b.useState(!1),[ve,L]=b.useState(!1),[ge,Se]=b.useState(!1),[Ae,xe]=b.useState(!1),[Re,je]=b.useState(0),[Tt,nt]=b.useState(0),Te=b.useRef(s.duration||H||wn),ot=b.useRef(null),G=b.useRef(null),cr=v===0,lr=v+1<=m,ee=s.type,ze=s.dismissible!==!1,dr=s.className||"",ur=s.descriptionClassName||"",rt=b.useMemo(()=>x.findIndex(R=>R.toastId===s.id)||0,[x,s.id]),fr=b.useMemo(()=>{var R;return(R=s.closeButton)!=null?R:N},[s.closeButton,N]),yn=b.useMemo(()=>s.duration||H||wn,[s.duration,H]),Pt=b.useRef(0),Ie=b.useRef(0),mn=b.useRef(0),He=b.useRef(null),[hr,pr]=O.split("-"),vn=b.useMemo(()=>x.reduce((R,U,X)=>X>=rt?R:R+U.height,0),[x,rt]),gn=Nr(),yr=s.invert||h,$t=ee==="loading";Ie.current=b.useMemo(()=>rt*j+vn,[rt,vn]),b.useEffect(()=>{Te.current=yn},[yn]),b.useEffect(()=>{B(!0)},[]),b.useEffect(()=>{const R=G.current;if(R){const U=R.getBoundingClientRect().height;return nt(U),g(X=>[{toastId:s.id,height:U,position:s.position},...X]),()=>g(X=>X.filter(te=>te.toastId!==s.id))}},[g,s.id]),b.useLayoutEffect(()=>{if(!P)return;const R=G.current,U=R.style.height;R.style.height="auto";const X=R.getBoundingClientRect().height;R.style.height=U,nt(X),g(te=>te.find(Y=>Y.toastId===s.id)?te.map(Y=>Y.toastId===s.id?{...Y,height:X}:Y):[{toastId:s.id,height:X,position:s.position},...te])},[P,s.title,s.description,g,s.id,s.jsx,s.action,s.cancel]);const Me=b.useCallback(()=>{Z(!0),je(Ie.current),g(R=>R.filter(U=>U.toastId!==s.id)),setTimeout(()=>{w(s)},Hr)},[s,w,g,Ie]);b.useEffect(()=>{if(s.promise&&ee==="loading"||s.duration===1/0||s.type==="loading")return;let R;return M||y||gn?(()=>{if(mn.current<Pt.current){const te=new Date().getTime()-Pt.current;Te.current=Te.current-te}mn.current=new Date().getTime()})():(()=>{Te.current!==1/0&&(Pt.current=new Date().getTime(),R=setTimeout(()=>{s.onAutoClose==null||s.onAutoClose.call(s,s),Me()},Te.current))})(),()=>clearTimeout(R)},[M,y,s,ee,gn,Me]),b.useEffect(()=>{s.delete&&(Me(),s.onDismiss==null||s.onDismiss.call(s,s))},[Me,s.delete]);function mr(){var R;if(T!=null&&T.loading){var U;return b.createElement("div",{className:fe(S==null?void 0:S.loader,s==null||(U=s.classNames)==null?void 0:U.loader,"sonner-loader"),"data-visible":ee==="loading"},T.loading)}return b.createElement(br,{className:fe(S==null?void 0:S.loader,s==null||(R=s.classNames)==null?void 0:R.loader),visible:ee==="loading"})}const vr=s.icon||(T==null?void 0:T[ee])||xr(ee);var xn,kn;return b.createElement("li",{tabIndex:0,ref:G,className:fe(D,dr,S==null?void 0:S.toast,s==null||(t=s.classNames)==null?void 0:t.toast,S==null?void 0:S.default,S==null?void 0:S[ee],s==null||(n=s.classNames)==null?void 0:n[ee]),"data-sonner-toast":"","data-rich-colors":(xn=s.richColors)!=null?xn:C,"data-styled":!(s.jsx||s.unstyled||p),"data-mounted":P,"data-promise":!!s.promise,"data-swiped":Ae,"data-removed":V,"data-visible":lr,"data-y-position":hr,"data-x-position":pr,"data-index":v,"data-front":cr,"data-swiping":ve,"data-dismissible":ze,"data-type":ee,"data-invert":yr,"data-swipe-out":ge,"data-swipe-direction":re,"data-expanded":!!(M||W&&P),"data-testid":s.testId,style:{"--index":v,"--toasts-before":v,"--z-index":k.length-v,"--offset":`${V?Re:Ie.current}px`,"--initial-height":W?"auto":`${Tt}px`,...E,...s.style},onDragEnd:()=>{L(!1),q(null),He.current=null},onPointerDown:R=>{R.button!==2&&($t||!ze||(ot.current=new Date,je(Ie.current),R.target.setPointerCapture(R.pointerId),R.target.tagName!=="BUTTON"&&(L(!0),He.current={x:R.clientX,y:R.clientY})))},onPointerUp:()=>{var R,U,X;if(ge||!ze)return;He.current=null;const te=Number(((R=G.current)==null?void 0:R.style.getPropertyValue("--swipe-amount-x").replace("px",""))||0),at=Number(((U=G.current)==null?void 0:U.style.getPropertyValue("--swipe-amount-y").replace("px",""))||0),Y=new Date().getTime()-((X=ot.current)==null?void 0:X.getTime()),ae=F==="x"?te:at,st=Math.abs(ae)/Y;if(Math.abs(ae)>=Ir||st>.11){je(Ie.current),s.onDismiss==null||s.onDismiss.call(s,s),Le(F==="x"?te>0?"right":"left":at>0?"down":"up"),Me(),Se(!0);return}else{var se,ie;(se=G.current)==null||se.style.setProperty("--swipe-amount-x","0px"),(ie=G.current)==null||ie.style.setProperty("--swipe-amount-y","0px")}xe(!1),L(!1),q(null)},onPointerMove:R=>{var U,X,te;if(!He.current||!ze||((U=window.getSelection())==null?void 0:U.toString().length)>0)return;const Y=R.clientY-He.current.y,ae=R.clientX-He.current.x;var st;const se=(st=e.swipeDirections)!=null?st:Fr(O);!F&&(Math.abs(ae)>1||Math.abs(Y)>1)&&q(Math.abs(ae)>Math.abs(Y)?"x":"y");let ie={x:0,y:0};const bn=Pe=>1/(1.5+Math.abs(Pe)/20);if(F==="y"){if(se.includes("top")||se.includes("bottom"))if(se.includes("top")&&Y<0||se.includes("bottom")&&Y>0)ie.y=Y;else{const Pe=Y*bn(Y);ie.y=Math.abs(Pe)<Math.abs(Y)?Pe:Y}}else if(F==="x"&&(se.includes("left")||se.includes("right")))if(se.includes("left")&&ae<0||se.includes("right")&&ae>0)ie.x=ae;else{const Pe=ae*bn(ae);ie.x=Math.abs(Pe)<Math.abs(ae)?Pe:ae}(Math.abs(ie.x)>0||Math.abs(ie.y)>0)&&xe(!0),(X=G.current)==null||X.style.setProperty("--swipe-amount-x",`${ie.x}px`),(te=G.current)==null||te.style.setProperty("--swipe-amount-y",`${ie.y}px`)}},fr&&!s.jsx&&ee!=="loading"?b.createElement("button",{"aria-label":A,"data-disabled":$t,"data-close-button":!0,onClick:$t||!ze?()=>{}:()=>{Me(),s.onDismiss==null||s.onDismiss.call(s,s)},className:fe(S==null?void 0:S.closeButton,s==null||(o=s.classNames)==null?void 0:o.closeButton)},(kn=T==null?void 0:T.close)!=null?kn:Er):null,(ee||s.icon||s.promise)&&s.icon!==null&&((T==null?void 0:T[ee])!==null||s.icon)?b.createElement("div",{"data-icon":"",className:fe(S==null?void 0:S.icon,s==null||(r=s.classNames)==null?void 0:r.icon)},s.promise||s.type==="loading"&&!s.icon?s.icon||mr():null,s.type!=="loading"?vr:null):null,b.createElement("div",{"data-content":"",className:fe(S==null?void 0:S.content,s==null||(a=s.classNames)==null?void 0:a.content)},b.createElement("div",{"data-title":"",className:fe(S==null?void 0:S.title,s==null||(i=s.classNames)==null?void 0:i.title)},s.jsx?s.jsx:typeof s.title=="function"?s.title():s.title),s.description?b.createElement("div",{"data-description":"",className:fe(I,ur,S==null?void 0:S.description,s==null||(c=s.classNames)==null?void 0:c.description)},typeof s.description=="function"?s.description():s.description):null),b.isValidElement(s.cancel)?s.cancel:s.cancel&&it(s.cancel)?b.createElement("button",{"data-button":!0,"data-cancel":!0,style:s.cancelButtonStyle||$,onClick:R=>{it(s.cancel)&&ze&&(s.cancel.onClick==null||s.cancel.onClick.call(s.cancel,R),Me())},className:fe(S==null?void 0:S.cancelButton,s==null||(u=s.classNames)==null?void 0:u.cancelButton)},s.cancel.label):null,b.isValidElement(s.action)?s.action:s.action&&it(s.action)?b.createElement("button",{"data-button":!0,"data-action":!0,style:s.actionButtonStyle||z,onClick:R=>{it(s.action)&&(s.action.onClick==null||s.action.onClick.call(s.action,R),!R.defaultPrevented&&Me())},className:fe(S==null?void 0:S.actionButton,s==null||(l=s.classNames)==null?void 0:l.actionButton)},s.action.label):null)};function Mn(){if(typeof window>"u"||typeof document>"u")return"ltr";const e=document.documentElement.getAttribute("dir");return e==="auto"||!e?window.getComputedStyle(document.documentElement).direction:e}function Br(e,t){const n={};return[e,t].forEach((o,r)=>{const a=r===1,i=a?"--mobile-offset":"--offset",c=a?Lr:Dr;function u(l){["top","right","bottom","left"].forEach(h=>{n[`${i}-${h}`]=typeof l=="number"?`${l}px`:l})}typeof o=="number"||typeof o=="string"?u(o):typeof o=="object"?["top","right","bottom","left"].forEach(l=>{o[l]===void 0?n[`${i}-${l}`]=c:n[`${i}-${l}`]=typeof o[l]=="number"?`${o[l]}px`:o[l]}):u(c)}),n}const H1=b.forwardRef(function(t,n){const{id:o,invert:r,position:a="bottom-right",hotkey:i=["altKey","KeyT"],expand:c,closeButton:u,className:l,offset:h,mobileOffset:s,theme:p="light",richColors:y,duration:g,style:m,visibleToasts:x=Or,toastOptions:v,dir:k=Mn(),gap:M=zr,icons:w,containerAriaLabel:C="Notifications"}=t,[N,E]=b.useState([]),$=b.useMemo(()=>o?N.filter(P=>P.toasterId===o):N.filter(P=>!P.toasterId),[N,o]),z=b.useMemo(()=>Array.from(new Set([a].concat($.filter(P=>P.position).map(P=>P.position)))),[$,a]),[D,I]=b.useState([]),[H,O]=b.useState(!1),[j,W]=b.useState(!1),[S,T]=b.useState(p!=="system"?p:typeof window<"u"&&window.matchMedia&&window.matchMedia("(prefers-color-scheme: dark)").matches?"dark":"light"),A=b.useRef(null),F=i.join("+").replace(/Key/g,"").replace(/Digit/g,""),q=b.useRef(null),re=b.useRef(!1),Le=b.useCallback(P=>{E(B=>{var V;return(V=B.find(Z=>Z.id===P.id))!=null&&V.delete||K.dismiss(P.id),B.filter(({id:Z})=>Z!==P.id)})},[]);return b.useEffect(()=>K.subscribe(P=>{if(P.dismiss){requestAnimationFrame(()=>{E(B=>B.map(V=>V.id===P.id?{...V,delete:!0}:V))});return}setTimeout(()=>{Xn.flushSync(()=>{E(B=>{const V=B.findIndex(Z=>Z.id===P.id);return V!==-1?[...B.slice(0,V),{...B[V],...P},...B.slice(V+1)]:[P,...B]})})})}),[N]),b.useEffect(()=>{if(p!=="system"){T(p);return}if(p==="system"&&(window.matchMedia&&window.matchMedia("(prefers-color-scheme: dark)").matches?T("dark"):T("light")),typeof window>"u")return;const P=window.matchMedia("(prefers-color-scheme: dark)");try{P.addEventListener("change",({matches:B})=>{T(B?"dark":"light")})}catch{P.addListener(({matches:V})=>{try{T(V?"dark":"light")}catch(Z){console.error(Z)}})}},[p]),b.useEffect(()=>{N.length<=1&&O(!1)},[N]),b.useEffect(()=>{const P=B=>{var V;if(i.every(L=>B[L]||B.code===L)){var ve;O(!0),(ve=A.current)==null||ve.focus()}B.code==="Escape"&&(document.activeElement===A.current||(V=A.current)!=null&&V.contains(document.activeElement))&&O(!1)};return document.addEventListener("keydown",P),()=>document.removeEventListener("keydown",P)},[i]),b.useEffect(()=>{if(A.current)return()=>{q.current&&(q.current.focus({preventScroll:!0}),q.current=null,re.current=!1)}},[A.current]),b.createElement("section",{ref:n,"aria-label":`${C} ${F}`,tabIndex:-1,"aria-live":"polite","aria-relevant":"additions text","aria-atomic":"false",suppressHydrationWarning:!0},z.map((P,B)=>{var V;const[Z,ve]=P.split("-");return $.length?b.createElement("ol",{key:P,dir:k==="auto"?Mn():k,tabIndex:-1,ref:A,className:l,"data-sonner-toaster":!0,"data-sonner-theme":S,"data-y-position":Z,"data-x-position":ve,style:{"--front-toast-height":`${((V=D[0])==null?void 0:V.height)||0}px`,"--width":`${jr}px`,"--gap":`${M}px`,...m,...Br(h,s)},onBlur:L=>{re.current&&!L.currentTarget.contains(L.relatedTarget)&&(re.current=!1,q.current&&(q.current.focus({preventScroll:!0}),q.current=null))},onFocus:L=>{L.target instanceof HTMLElement&&L.target.dataset.dismissible==="false"||re.current||(re.current=!0,q.current=L.relatedTarget)},onMouseEnter:()=>O(!0),onMouseMove:()=>O(!0),onMouseLeave:()=>{j||O(!1)},onDragEnd:()=>O(!1),onPointerDown:L=>{L.target instanceof HTMLElement&&L.target.dataset.dismissible==="false"||W(!0)},onPointerUp:()=>W(!1)},$.filter(L=>!L.position&&B===0||L.position===P).map((L,ge)=>{var Se,Ae;return b.createElement(Vr,{key:L.id,icons:w,index:ge,toast:L,defaultRichColors:y,duration:(Se=v==null?void 0:v.duration)!=null?Se:g,className:v==null?void 0:v.className,descriptionClassName:v==null?void 0:v.descriptionClassName,invert:r,visibleToasts:x,closeButton:(Ae=v==null?void 0:v.closeButton)!=null?Ae:u,interacting:j,position:P,style:v==null?void 0:v.style,unstyled:v==null?void 0:v.unstyled,classNames:v==null?void 0:v.classNames,cancelButtonStyle:v==null?void 0:v.cancelButtonStyle,actionButtonStyle:v==null?void 0:v.actionButtonStyle,closeButtonAriaLabel:v==null?void 0:v.closeButtonAriaLabel,removeToast:Le,toasts:$.filter(xe=>xe.position==L.position),heights:D.filter(xe=>xe.position==L.position),setHeights:I,expandByDefault:c,gap:M,expanded:H,swipeDirections:t.swipeDirections})})):null}))});/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const qr=e=>e.replace(/([a-z0-9])([A-Z])/g,"$1-$2").toLowerCase(),Kn=(...e)=>e.filter((t,n,o)=>!!t&&t.trim()!==""&&o.indexOf(t)===n).join(" ").trim();/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */var Wr={xmlns:"http://www.w3.org/2000/svg",width:24,height:24,viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:2,strokeLinecap:"round",strokeLinejoin:"round"};/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ur=d.forwardRef(({color:e="currentColor",size:t=24,strokeWidth:n=2,absoluteStrokeWidth:o,className:r="",children:a,iconNode:i,...c},u)=>d.createElement("svg",{ref:u,...Wr,width:t,height:t,stroke:e,strokeWidth:o?Number(n)*24/Number(t):n,className:Kn("lucide",r),...c},[...i.map(([l,h])=>d.createElement(l,h)),...Array.isArray(a)?a:[a]]));/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const f=(e,t)=>{const n=d.forwardRef(({className:o,...r},a)=>d.createElement(Ur,{ref:a,iconNode:t,className:Kn(`lucide-${qr(e)}`,o),...r}));return n.displayName=`${e}`,n};/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Yr=[["circle",{cx:"16",cy:"4",r:"1",key:"1grugj"}],["path",{d:"m18 19 1-7-6 1",key:"r0i19z"}],["path",{d:"m5 8 3-3 5.5 3-2.36 3.5",key:"9ptxx2"}],["path",{d:"M4.24 14.5a5 5 0 0 0 6.88 6",key:"10kmtu"}],["path",{d:"M13.76 17.5a5 5 0 0 0-6.88-6",key:"2qq6rc"}]],F1=f("Accessibility",Yr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Xr=[["path",{d:"M22 12h-2.48a2 2 0 0 0-1.93 1.46l-2.35 8.36a.25.25 0 0 1-.48 0L9.24 2.18a.25.25 0 0 0-.48 0l-2.35 8.36A2 2 0 0 1 4.49 12H2",key:"169zse"}]],V1=f("Activity",Xr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Zr=[["rect",{width:"20",height:"5",x:"2",y:"3",rx:"1",key:"1wp1u1"}],["path",{d:"M4 8v11a2 2 0 0 0 2 2h2",key:"tvwodi"}],["path",{d:"M20 8v11a2 2 0 0 1-2 2h-2",key:"1gkqxj"}],["path",{d:"m9 15 3-3 3 3",key:"1pd0qc"}],["path",{d:"M12 12v9",key:"192myk"}]],B1=f("ArchiveRestore",Zr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Gr=[["rect",{width:"20",height:"5",x:"2",y:"3",rx:"1",key:"1wp1u1"}],["path",{d:"M4 8v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8",key:"1s80jp"}],["path",{d:"M10 12h4",key:"a56b0p"}]],q1=f("Archive",Gr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Kr=[["path",{d:"m3 16 4 4 4-4",key:"1co6wj"}],["path",{d:"M7 20V4",key:"1yoxec"}],["path",{d:"m21 8-4-4-4 4",key:"1c9v7m"}],["path",{d:"M17 4v16",key:"7dpous"}]],W1=f("ArrowDownUp",Kr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Qr=[["path",{d:"M12 5v14",key:"s699le"}],["path",{d:"m19 12-7 7-7-7",key:"1idqje"}]],U1=f("ArrowDown",Qr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Jr=[["path",{d:"m12 19-7-7 7-7",key:"1l729n"}],["path",{d:"M19 12H5",key:"x3x0zl"}]],Y1=f("ArrowLeft",Jr);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ea=[["path",{d:"m16 3 4 4-4 4",key:"1x1c3m"}],["path",{d:"M20 7H4",key:"zbl0bi"}],["path",{d:"m8 21-4-4 4-4",key:"h9nckh"}],["path",{d:"M4 17h16",key:"g4d7ey"}]],X1=f("ArrowRightLeft",ea);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ta=[["path",{d:"M5 12h14",key:"1ays0h"}],["path",{d:"m12 5 7 7-7 7",key:"xquz4c"}]],Z1=f("ArrowRight",ta);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const na=[["path",{d:"m21 16-4 4-4-4",key:"f6ql7i"}],["path",{d:"M17 20V4",key:"1ejh1v"}],["path",{d:"m3 8 4-4 4 4",key:"11wl7u"}],["path",{d:"M7 4v16",key:"1glfcx"}]],G1=f("ArrowUpDown",na);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const oa=[["path",{d:"M7 7h10v10",key:"1tivn9"}],["path",{d:"M7 17 17 7",key:"1vkiza"}]],K1=f("ArrowUpRight",oa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ra=[["path",{d:"M5 3h14",key:"7usisc"}],["path",{d:"m18 13-6-6-6 6",key:"1kf1n9"}],["path",{d:"M12 7v14",key:"1akyts"}]],Q1=f("ArrowUpToLine",ra);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const aa=[["path",{d:"m5 12 7-7 7 7",key:"hav0vg"}],["path",{d:"M12 19V5",key:"x0mq9r"}]],J1=f("ArrowUp",aa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const sa=[["circle",{cx:"12",cy:"12",r:"1",key:"41hilf"}],["path",{d:"M20.2 20.2c2.04-2.03.02-7.36-4.5-11.9-4.54-4.52-9.87-6.54-11.9-4.5-2.04 2.03-.02 7.36 4.5 11.9 4.54 4.52 9.87 6.54 11.9 4.5Z",key:"1l2ple"}],["path",{d:"M15.7 15.7c4.52-4.54 6.54-9.87 4.5-11.9-2.03-2.04-7.36-.02-11.9 4.5-4.52 4.54-6.54 9.87-4.5 11.9 2.03 2.04 7.36.02 11.9-4.5Z",key:"1wam0m"}]],eu=f("Atom",sa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ia=[["path",{d:"M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 1 6.74 0 4 4 0 0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 0 0 1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76Z",key:"3c2336"}],["path",{d:"m9 12 2 2 4-4",key:"dzmm74"}]],tu=f("BadgeCheck",ia);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ca=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"m4.9 4.9 14.2 14.2",key:"1m5liu"}]],nu=f("Ban",ca);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const la=[["path",{d:"M10.268 21a2 2 0 0 0 3.464 0",key:"vwvbt9"}],["path",{d:"M3.262 15.326A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326",key:"11g9vi"}]],ou=f("Bell",la);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const da=[["path",{d:"M6 12h9a4 4 0 0 1 0 8H7a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1h7a4 4 0 0 1 0 8",key:"mg9rjx"}]],ru=f("Bold",da);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ua=[["path",{d:"M12 7v14",key:"1akyts"}],["path",{d:"M3 18a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1h5a4 4 0 0 1 4 4 4 4 0 0 1 4-4h5a1 1 0 0 1 1 1v13a1 1 0 0 1-1 1h-6a3 3 0 0 0-3 3 3 3 0 0 0-3-3z",key:"ruj8y"}]],au=f("BookOpen",ua);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const fa=[["path",{d:"m19 21-7-4-7 4V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v16z",key:"1fy3hk"}]],su=f("Bookmark",fa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ha=[["path",{d:"M12 8V4H8",key:"hb8ula"}],["rect",{width:"16",height:"12",x:"4",y:"8",rx:"2",key:"enze0r"}],["path",{d:"M2 14h2",key:"vft8re"}],["path",{d:"M20 14h2",key:"4cs60a"}],["path",{d:"M15 13v2",key:"1xurst"}],["path",{d:"M9 13v2",key:"rq6x2g"}]],iu=f("Bot",ha);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const pa=[["path",{d:"M8 3H7a2 2 0 0 0-2 2v5a2 2 0 0 1-2 2 2 2 0 0 1 2 2v5c0 1.1.9 2 2 2h1",key:"ezmyqa"}],["path",{d:"M16 21h1a2 2 0 0 0 2-2v-5c0-1.1.9-2 2-2a2 2 0 0 1-2-2V5a2 2 0 0 0-2-2h-1",key:"e1hn23"}]],cu=f("Braces",pa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ya=[["path",{d:"M12 5a3 3 0 1 0-5.997.125 4 4 0 0 0-2.526 5.77 4 4 0 0 0 .556 6.588A4 4 0 1 0 12 18Z",key:"l5xja"}],["path",{d:"M12 5a3 3 0 1 1 5.997.125 4 4 0 0 1 2.526 5.77 4 4 0 0 1-.556 6.588A4 4 0 1 1 12 18Z",key:"ep3f8r"}],["path",{d:"M15 13a4.5 4.5 0 0 1-3-4 4.5 4.5 0 0 1-3 4",key:"1p4c4q"}],["path",{d:"M17.599 6.5a3 3 0 0 0 .399-1.375",key:"tmeiqw"}],["path",{d:"M6.003 5.125A3 3 0 0 0 6.401 6.5",key:"105sqy"}],["path",{d:"M3.477 10.896a4 4 0 0 1 .585-.396",key:"ql3yin"}],["path",{d:"M19.938 10.5a4 4 0 0 1 .585.396",key:"1qfode"}],["path",{d:"M6 18a4 4 0 0 1-1.967-.516",key:"2e4loj"}],["path",{d:"M19.967 17.484A4 4 0 0 1 18 18",key:"159ez6"}]],lu=f("Brain",ya);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ma=[["path",{d:"M21 7.5V6a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h3.5",key:"1osxxc"}],["path",{d:"M16 2v4",key:"4m81vk"}],["path",{d:"M8 2v4",key:"1cmpym"}],["path",{d:"M3 10h5",key:"r794hk"}],["path",{d:"M17.5 17.5 16 16.3V14",key:"akvzfd"}],["circle",{cx:"16",cy:"16",r:"6",key:"qoo3c4"}]],du=f("CalendarClock",ma);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const va=[["path",{d:"M8 2v4",key:"1cmpym"}],["path",{d:"M16 2v4",key:"4m81vk"}],["rect",{width:"18",height:"18",x:"3",y:"4",rx:"2",key:"1hopcy"}],["path",{d:"M3 10h18",key:"8toen8"}],["path",{d:"M8 14h.01",key:"6423bh"}],["path",{d:"M12 14h.01",key:"1etili"}],["path",{d:"M16 14h.01",key:"1gbofw"}],["path",{d:"M8 18h.01",key:"lrp35t"}],["path",{d:"M12 18h.01",key:"mhygvu"}],["path",{d:"M16 18h.01",key:"kzsmim"}]],uu=f("CalendarDays",va);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ga=[["path",{d:"M8 2v4",key:"1cmpym"}],["path",{d:"M16 2v4",key:"4m81vk"}],["rect",{width:"18",height:"18",x:"3",y:"4",rx:"2",key:"1hopcy"}],["path",{d:"M3 10h18",key:"8toen8"}]],fu=f("Calendar",ga);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const xa=[["path",{d:"M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z",key:"1tc9qg"}],["circle",{cx:"12",cy:"13",r:"3",key:"1vg3eu"}]],hu=f("Camera",xa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ka=[["path",{d:"M12 5c.67 0 1.35.09 2 .26 1.78-2 5.03-2.84 6.42-2.26 1.4.58-.42 7-.42 7 .57 1.07 1 2.24 1 3.44C21 17.9 16.97 21 12 21s-9-3-9-7.56c0-1.25.5-2.4 1-3.44 0 0-1.89-6.42-.5-7 1.39-.58 4.72.23 6.5 2.23A9.04 9.04 0 0 1 12 5Z",key:"x6xyqk"}],["path",{d:"M8 14v.5",key:"1nzgdb"}],["path",{d:"M16 14v.5",key:"1lajdz"}],["path",{d:"M11.25 16.25h1.5L12 17l-.75-.75Z",key:"12kq1m"}]],pu=f("Cat",ka);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ba=[["path",{d:"M3 3v16a2 2 0 0 0 2 2h16",key:"c24i48"}],["path",{d:"M18 17V9",key:"2bz60n"}],["path",{d:"M13 17V5",key:"1frdt8"}],["path",{d:"M8 17v-3",key:"17ska0"}]],yu=f("ChartColumn",ba);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const wa=[["path",{d:"M3 3v16a2 2 0 0 0 2 2h16",key:"c24i48"}],["path",{d:"m19 9-5 5-4-4-3 3",key:"2osh9i"}]],mu=f("ChartLine",wa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ma=[["path",{d:"M20 6 9 17l-5-5",key:"1gmf2c"}]],vu=f("Check",Ma);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const _a=[["path",{d:"m6 9 6 6 6-6",key:"qrunsl"}]],gu=f("ChevronDown",_a);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ca=[["path",{d:"m15 18-6-6 6-6",key:"1wnfg3"}]],xu=f("ChevronLeft",Ca);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ea=[["path",{d:"m9 18 6-6-6-6",key:"mthhwq"}]],ku=f("ChevronRight",Ea);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Na=[["path",{d:"m18 15-6-6-6 6",key:"153udz"}]],bu=f("ChevronUp",Na);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Sa=[["path",{d:"m17 11-5-5-5 5",key:"e8nh98"}],["path",{d:"m17 18-5-5-5 5",key:"2avn1x"}]],wu=f("ChevronsUp",Sa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Aa=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["line",{x1:"12",x2:"12",y1:"8",y2:"12",key:"1pkeuh"}],["line",{x1:"12",x2:"12.01",y1:"16",y2:"16",key:"4dfq90"}]],Mu=f("CircleAlert",Aa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ra=[["path",{d:"M21.801 10A10 10 0 1 1 17 3.335",key:"yps3ct"}],["path",{d:"m9 11 3 3L22 4",key:"1pflzl"}]],_u=f("CircleCheckBig",Ra);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ta=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"m9 12 2 2 4-4",key:"dzmm74"}]],Cu=f("CircleCheck",Ta);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Pa=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3",key:"1u773s"}],["path",{d:"M12 17h.01",key:"p32p05"}]],Eu=f("CircleHelp",Pa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const $a=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"m15 9-6 6",key:"1uzhvr"}],["path",{d:"m9 9 6 6",key:"z0biqf"}]],Nu=f("CircleX",$a);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Oa=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}]],Su=f("Circle",Oa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Da=[["rect",{width:"8",height:"4",x:"8",y:"2",rx:"1",ry:"1",key:"tgr4d6"}],["path",{d:"M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2",key:"116196"}],["path",{d:"m9 14 2 2 4-4",key:"df797q"}]],Au=f("ClipboardCheck",Da);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const La=[["rect",{width:"8",height:"4",x:"8",y:"2",rx:"1",ry:"1",key:"tgr4d6"}],["path",{d:"M8 4H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2",key:"4jdomd"}],["path",{d:"M16 4h2a2 2 0 0 1 2 2v4",key:"3hqy98"}],["path",{d:"M21 14H11",key:"1bme5i"}],["path",{d:"m15 10-4 4 4 4",key:"5dvupr"}]],Ru=f("ClipboardCopy",La);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ja=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["polyline",{points:"12 6 12 12 16 14",key:"68esgv"}]],Tu=f("Clock",ja);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const za=[["path",{d:"m18 16 4-4-4-4",key:"1inbqp"}],["path",{d:"m6 8-4 4 4 4",key:"15zrgr"}],["path",{d:"m14.5 4-5 16",key:"e7oirm"}]],Pu=f("CodeXml",za);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ia=[["polyline",{points:"16 18 22 12 16 6",key:"z7tu5w"}],["polyline",{points:"8 6 2 12 8 18",key:"1eg1df"}]],$u=f("Code",Ia);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ha=[["circle",{cx:"8",cy:"8",r:"6",key:"3yglwk"}],["path",{d:"M18.09 10.37A6 6 0 1 1 10.34 18",key:"t5s6rm"}],["path",{d:"M7 6h1v4",key:"1obek4"}],["path",{d:"m16.71 13.88.7.71-2.82 2.82",key:"1rbuyh"}]],Ou=f("Coins",Ha);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Fa=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M12 3v18",key:"108xh3"}]],Du=f("Columns2",Fa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Va=[["path",{d:"m16.24 7.76-1.804 5.411a2 2 0 0 1-1.265 1.265L7.76 16.24l1.804-5.411a2 2 0 0 1 1.265-1.265z",key:"9ktpf1"}],["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}]],Lu=f("Compass",Va);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ba=[["rect",{width:"14",height:"14",x:"8",y:"8",rx:"2",ry:"2",key:"17jyea"}],["path",{d:"M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2",key:"zix9uf"}]],ju=f("Copy",Ba);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const qa=[["polyline",{points:"9 14 4 9 9 4",key:"881910"}],["path",{d:"M20 20v-7a4 4 0 0 0-4-4H4",key:"1nkjon"}]],zu=f("CornerUpLeft",qa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Wa=[["rect",{width:"16",height:"16",x:"4",y:"4",rx:"2",key:"14l7u7"}],["rect",{width:"6",height:"6",x:"9",y:"9",rx:"1",key:"5aljv4"}],["path",{d:"M15 2v2",key:"13l42r"}],["path",{d:"M15 20v2",key:"15mkzm"}],["path",{d:"M2 15h2",key:"1gxd5l"}],["path",{d:"M2 9h2",key:"1bbxkp"}],["path",{d:"M20 15h2",key:"19e6y8"}],["path",{d:"M20 9h2",key:"19tzq7"}],["path",{d:"M9 2v2",key:"165o2o"}],["path",{d:"M9 20v2",key:"i2bqo8"}]],Iu=f("Cpu",Wa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ua=[["ellipse",{cx:"12",cy:"5",rx:"9",ry:"3",key:"msslwz"}],["path",{d:"M3 5V19A9 3 0 0 0 21 19V5",key:"1wlel7"}],["path",{d:"M3 12A9 3 0 0 0 21 12",key:"mv7ke4"}]],Hu=f("Database",Ua);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ya=[["path",{d:"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4",key:"ih7n3h"}],["polyline",{points:"7 10 12 15 17 10",key:"2ggqvy"}],["line",{x1:"12",x2:"12",y1:"15",y2:"3",key:"1vk2je"}]],Fu=f("Download",Ya);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Xa=[["path",{d:"M21.54 15H17a2 2 0 0 0-2 2v4.54",key:"1djwo0"}],["path",{d:"M7 3.34V5a3 3 0 0 0 3 3a2 2 0 0 1 2 2c0 1.1.9 2 2 2a2 2 0 0 0 2-2c0-1.1.9-2 2-2h3.17",key:"1tzkfa"}],["path",{d:"M11 21.95V18a2 2 0 0 0-2-2a2 2 0 0 1-2-2v-1a2 2 0 0 0-2-2H2.05",key:"14pb5j"}],["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}]],Vu=f("Earth",Xa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Za=[["circle",{cx:"12",cy:"12",r:"1",key:"41hilf"}],["circle",{cx:"19",cy:"12",r:"1",key:"1wjl8i"}],["circle",{cx:"5",cy:"12",r:"1",key:"1pcz8c"}]],Bu=f("Ellipsis",Za);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ga=[["path",{d:"M15 3h6v6",key:"1q9fwt"}],["path",{d:"M10 14 21 3",key:"gplh6r"}],["path",{d:"M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6",key:"a6xqqp"}]],qu=f("ExternalLink",Ga);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ka=[["path",{d:"M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49",key:"ct8e1f"}],["path",{d:"M14.084 14.158a3 3 0 0 1-4.242-4.242",key:"151rxh"}],["path",{d:"M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143",key:"13bj9a"}],["path",{d:"m2 2 20 20",key:"1ooewy"}]],Wu=f("EyeOff",Ka);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Qa=[["path",{d:"M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0",key:"1nclc0"}],["circle",{cx:"12",cy:"12",r:"3",key:"1v7zrd"}]],Uu=f("Eye",Qa);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ja=[["path",{d:"M10 12v-1",key:"v7bkov"}],["path",{d:"M10 18v-2",key:"1cjy8d"}],["path",{d:"M10 7V6",key:"dljcrl"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M15.5 22H18a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v16a2 2 0 0 0 .274 1.01",key:"gkbcor"}],["circle",{cx:"10",cy:"20",r:"2",key:"1xzdoj"}]],Yu=f("FileArchive",Ja);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const es=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M8 18v-1",key:"zg0ygc"}],["path",{d:"M12 18v-6",key:"17g6i2"}],["path",{d:"M16 18v-3",key:"j5jt4h"}]],Xu=f("FileChartColumn",es);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ts=[["path",{d:"M4 22h14a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v4",key:"1pf5j1"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"m3 15 2 2 4-4",key:"1lhrkk"}]],Zu=f("FileCheck2",ts);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ns=[["path",{d:"M4 22h14a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v4",key:"1pf5j1"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"m5 12-3 3 3 3",key:"oke12k"}],["path",{d:"m9 18 3-3-3-3",key:"112psh"}]],Gu=f("FileCode2",ns);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const os=[["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"m3.2 12.9-.9-.4",key:"1i3dj5"}],["path",{d:"m3.2 15.1-.9.4",key:"1fvgj0"}],["path",{d:"M4.677 21.5a2 2 0 0 0 1.313.5H18a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v2.5",key:"1yo3oz"}],["path",{d:"m4.9 11.2-.4-.9",key:"otmhb9"}],["path",{d:"m4.9 16.8-.4.9",key:"1b8z07"}],["path",{d:"m7.5 10.3-.4.9",key:"11k65u"}],["path",{d:"m7.5 17.7-.4-.9",key:"431x55"}],["path",{d:"m9.7 12.5-.9.4",key:"87sjan"}],["path",{d:"m9.7 15.5-.9-.4",key:"khqm91"}],["circle",{cx:"6",cy:"14",r:"3",key:"a1xfv6"}]],Ku=f("FileCog",os);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const rs=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["circle",{cx:"10",cy:"12",r:"2",key:"737tya"}],["path",{d:"m20 17-1.296-1.296a2.41 2.41 0 0 0-3.408 0L9 22",key:"wt3hpn"}]],Qu=f("FileImage",rs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const as=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M9 15h6",key:"cctwl0"}]],Ju=f("FileMinus",as);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ss=[["path",{d:"M10.5 22H18a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v8.4",key:"1d3kfm"}],["path",{d:"M8 18v-7.7L16 9v7",key:"1oie6o"}],["circle",{cx:"14",cy:"16",r:"2",key:"1bzzi3"}],["circle",{cx:"6",cy:"18",r:"2",key:"1fncim"}]],e0=f("FileMusic",ss);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const is=[["path",{d:"m18 5-2.414-2.414A2 2 0 0 0 14.172 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2",key:"142zxg"}],["path",{d:"M21.378 12.626a1 1 0 0 0-3.004-3.004l-4.01 4.012a2 2 0 0 0-.506.854l-.837 2.87a.5.5 0 0 0 .62.62l2.87-.837a2 2 0 0 0 .854-.506z",key:"2t3380"}],["path",{d:"M8 18h1",key:"13wk12"}]],t0=f("FilePenLine",is);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const cs=[["path",{d:"M12.5 22H18a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v9.5",key:"1couwa"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M13.378 15.626a1 1 0 1 0-3.004-3.004l-5.01 5.012a2 2 0 0 0-.506.854l-.837 2.87a.5.5 0 0 0 .62.62l2.87-.837a2 2 0 0 0 .854-.506z",key:"1y4qbx"}]],n0=f("FilePen",cs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ls=[["path",{d:"M4 22h14a2 2 0 0 0 2-2V7l-5-5H6a2 2 0 0 0-2 2v4",key:"1pf5j1"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M3 15h6",key:"4e2qda"}],["path",{d:"M6 12v6",key:"1u72j0"}]],o0=f("FilePlus2",ls);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ds=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M9 15h6",key:"cctwl0"}],["path",{d:"M12 18v-6",key:"17g6i2"}]],r0=f("FilePlus",ds);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const us=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M8 13h2",key:"yr2amv"}],["path",{d:"M14 13h2",key:"un5t4a"}],["path",{d:"M8 17h2",key:"2yhykz"}],["path",{d:"M14 17h2",key:"10kma7"}]],a0=f("FileSpreadsheet",us);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const fs=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"M10 9H8",key:"b1mrlr"}],["path",{d:"M16 13H8",key:"t4e002"}],["path",{d:"M16 17H8",key:"z1uh3a"}]],s0=f("FileText",fs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const hs=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}],["path",{d:"m10 11 5 3-5 3v-6Z",key:"7ntvm4"}]],i0=f("FileVideo",hs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ps=[["path",{d:"M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z",key:"1rqfz7"}],["path",{d:"M14 2v4a2 2 0 0 0 2 2h4",key:"tnqrlb"}]],c0=f("File",ps);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ys=[["path",{d:"M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1z",key:"i9b6wo"}],["line",{x1:"4",x2:"4",y1:"22",y2:"15",key:"1cm3nv"}]],l0=f("Flag",ys);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ms=[["path",{d:"M14 2v6a2 2 0 0 0 .245.96l5.51 10.08A2 2 0 0 1 18 22H6a2 2 0 0 1-1.755-2.96l5.51-10.08A2 2 0 0 0 10 8V2",key:"18mbvz"}],["path",{d:"M6.453 15h11.094",key:"3shlmq"}],["path",{d:"M8.5 2h7",key:"csnxdl"}]],d0=f("FlaskConical",ms);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const vs=[["path",{d:"M9 20H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H20a2 2 0 0 1 2 2v5",key:"1w6njk"}],["circle",{cx:"13",cy:"12",r:"2",key:"1j92g6"}],["path",{d:"M18 19c-2.8 0-5-2.2-5-5v8",key:"pkpw2h"}],["circle",{cx:"20",cy:"19",r:"2",key:"1obnsp"}]],u0=f("FolderGit2",vs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const gs=[["path",{d:"m6 14 1.5-2.9A2 2 0 0 1 9.24 10H20a2 2 0 0 1 1.94 2.5l-1.54 6a2 2 0 0 1-1.95 1.5H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H18a2 2 0 0 1 2 2v2",key:"usdka0"}]],f0=f("FolderOpen",gs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const xs=[["path",{d:"M12 10v6",key:"1bos4e"}],["path",{d:"M9 13h6",key:"1uhe8q"}],["path",{d:"M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z",key:"1kt360"}]],h0=f("FolderPlus",xs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ks=[["path",{d:"M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z",key:"1kt360"}]],p0=f("Folder",ks);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const bs=[["path",{d:"m12 14 4-4",key:"9kzdfg"}],["path",{d:"M3.34 19a10 10 0 1 1 17.32 0",key:"19p75a"}]],y0=f("Gauge",bs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ws=[["line",{x1:"6",x2:"6",y1:"3",y2:"15",key:"17qcm7"}],["circle",{cx:"18",cy:"6",r:"3",key:"1h7g24"}],["circle",{cx:"6",cy:"18",r:"3",key:"fqmcym"}],["path",{d:"M18 9a9 9 0 0 1-9 9",key:"n2h4wq"}]],m0=f("GitBranch",ws);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ms=[["circle",{cx:"18",cy:"18",r:"3",key:"1xkwt0"}],["circle",{cx:"6",cy:"6",r:"3",key:"1lh9wr"}],["path",{d:"M13 6h3a2 2 0 0 1 2 2v7",key:"1yeb86"}],["line",{x1:"6",x2:"6",y1:"9",y2:"21",key:"rroup"}]],v0=f("GitPullRequest",Ms);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const _s=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20",key:"13o1zl"}],["path",{d:"M2 12h20",key:"9i4pu4"}]],g0=f("Globe",_s);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Cs=[["path",{d:"M12 13V2l8 4-8 4",key:"5wlwwj"}],["path",{d:"M20.561 10.222a9 9 0 1 1-12.55-5.29",key:"1c0wjv"}],["path",{d:"M8.002 9.997a5 5 0 1 0 8.9 2.02",key:"gb1g7m"}]],x0=f("Goal",Cs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Es=[["circle",{cx:"9",cy:"12",r:"1",key:"1vctgf"}],["circle",{cx:"9",cy:"5",r:"1",key:"hp0tcf"}],["circle",{cx:"9",cy:"19",r:"1",key:"fkjjf6"}],["circle",{cx:"15",cy:"12",r:"1",key:"1tmaij"}],["circle",{cx:"15",cy:"5",r:"1",key:"19l28e"}],["circle",{cx:"15",cy:"19",r:"1",key:"f4zoj3"}]],k0=f("GripVertical",Es);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ns=[["path",{d:"M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8",key:"1357e3"}],["path",{d:"M3 3v5h5",key:"1xhq8a"}],["path",{d:"M12 7v5l4 2",key:"1fdv2h"}]],b0=f("History",Ns);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ss=[["path",{d:"M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8",key:"5wwlr5"}],["path",{d:"M3 10a2 2 0 0 1 .709-1.528l7-5.999a2 2 0 0 1 2.582 0l7 5.999A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z",key:"1d0kgt"}]],w0=f("House",Ss);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const As=[["path",{d:"M10.3 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v10l-3.1-3.1a2 2 0 0 0-2.814.014L6 21",key:"9csbqa"}],["path",{d:"m14 19 3 3v-5.5",key:"9ldu5r"}],["path",{d:"m17 22 3-3",key:"1nkfve"}],["circle",{cx:"9",cy:"9",r:"2",key:"af1f0g"}]],M0=f("ImageDown",As);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Rs=[["path",{d:"M16 5h6",key:"1vod17"}],["path",{d:"M19 2v6",key:"4bpg5p"}],["path",{d:"M21 11.5V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h7.5",key:"1ue2ih"}],["path",{d:"m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21",key:"1xmnt7"}],["circle",{cx:"9",cy:"9",r:"2",key:"af1f0g"}]],_0=f("ImagePlus",Rs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ts=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",ry:"2",key:"1m3agn"}],["circle",{cx:"9",cy:"9",r:"2",key:"af1f0g"}],["path",{d:"m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21",key:"1xmnt7"}]],C0=f("Image",Ts);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ps=[["polyline",{points:"22 12 16 12 14 15 10 15 8 12 2 12",key:"o97t9d"}],["path",{d:"M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z",key:"oot6mr"}]],E0=f("Inbox",Ps);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const $s=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["path",{d:"M12 16v-4",key:"1dtifu"}],["path",{d:"M12 8h.01",key:"e9boi3"}]],N0=f("Info",$s);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Os=[["line",{x1:"19",x2:"10",y1:"4",y2:"4",key:"15jd3p"}],["line",{x1:"14",x2:"5",y1:"20",y2:"20",key:"bu0au3"}],["line",{x1:"15",x2:"9",y1:"4",y2:"20",key:"uljnxc"}]],S0=f("Italic",Os);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ds=[["path",{d:"M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z",key:"1s6t7t"}],["circle",{cx:"16.5",cy:"7.5",r:".5",fill:"currentColor",key:"w0ekpg"}]],A0=f("KeyRound",Ds);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ls=[["path",{d:"M10 8h.01",key:"1r9ogq"}],["path",{d:"M12 12h.01",key:"1mp3jc"}],["path",{d:"M14 8h.01",key:"1primd"}],["path",{d:"M16 12h.01",key:"1l6xoz"}],["path",{d:"M18 8h.01",key:"emo2bl"}],["path",{d:"M6 8h.01",key:"x9i8wu"}],["path",{d:"M7 16h10",key:"wp8him"}],["path",{d:"M8 12h.01",key:"czm47f"}],["rect",{width:"20",height:"16",x:"2",y:"4",rx:"2",key:"18n3k1"}]],R0=f("Keyboard",Ls);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const js=[["path",{d:"M12.83 2.18a2 2 0 0 0-1.66 0L2.6 6.08a1 1 0 0 0 0 1.83l8.58 3.91a2 2 0 0 0 1.66 0l8.58-3.9a1 1 0 0 0 0-1.83z",key:"zw3jo"}],["path",{d:"M2 12a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 12",key:"1wduqc"}],["path",{d:"M2 17a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 17",key:"kqbvx6"}]],T0=f("Layers",js);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const zs=[["rect",{width:"7",height:"9",x:"3",y:"3",rx:"1",key:"10lvy0"}],["rect",{width:"7",height:"5",x:"14",y:"3",rx:"1",key:"16une8"}],["rect",{width:"7",height:"9",x:"14",y:"12",rx:"1",key:"1hutg5"}],["rect",{width:"7",height:"5",x:"3",y:"16",rx:"1",key:"ldoo1y"}]],P0=f("LayoutDashboard",zs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Is=[["rect",{width:"7",height:"18",x:"3",y:"3",rx:"1",key:"2obqm"}],["rect",{width:"7",height:"7",x:"14",y:"3",rx:"1",key:"6d4xhi"}],["rect",{width:"7",height:"7",x:"14",y:"14",rx:"1",key:"nxv5o0"}]],$0=f("LayoutPanelLeft",Is);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Hs=[["rect",{width:"18",height:"7",x:"3",y:"3",rx:"1",key:"f1a2em"}],["rect",{width:"7",height:"7",x:"3",y:"14",rx:"1",key:"1bb6yr"}],["rect",{width:"7",height:"7",x:"14",y:"14",rx:"1",key:"nxv5o0"}]],O0=f("LayoutPanelTop",Hs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Fs=[["path",{d:"m16 6 4 14",key:"ji33uf"}],["path",{d:"M12 6v14",key:"1n7gus"}],["path",{d:"M8 8v12",key:"1gg7y9"}],["path",{d:"M4 4v16",key:"6qkkli"}]],D0=f("Library",Fs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Vs=[["path",{d:"M15 14c.2-1 .7-1.7 1.5-2.5 1-.9 1.5-2.2 1.5-3.5A6 6 0 0 0 6 8c0 1 .2 2.2 1.5 3.5.7.7 1.3 1.5 1.5 2.5",key:"1gvzjb"}],["path",{d:"M9 18h6",key:"x1upvd"}],["path",{d:"M10 22h4",key:"ceow96"}]],L0=f("Lightbulb",Vs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Bs=[["path",{d:"M9 17H7A5 5 0 0 1 7 7h2",key:"8i5ue5"}],["path",{d:"M15 7h2a5 5 0 1 1 0 10h-2",key:"1b9ql8"}],["line",{x1:"8",x2:"16",y1:"12",y2:"12",key:"1jonct"}]],j0=f("Link2",Bs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const qs=[["path",{d:"m3 17 2 2 4-4",key:"1jhpwq"}],["path",{d:"m3 7 2 2 4-4",key:"1obspn"}],["path",{d:"M13 6h8",key:"15sg57"}],["path",{d:"M13 12h8",key:"h98zly"}],["path",{d:"M13 18h8",key:"oe0vm4"}]],z0=f("ListChecks",qs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ws=[["rect",{x:"3",y:"5",width:"6",height:"6",rx:"1",key:"1defrl"}],["path",{d:"m3 17 2 2 4-4",key:"1jhpwq"}],["path",{d:"M13 6h8",key:"15sg57"}],["path",{d:"M13 12h8",key:"h98zly"}],["path",{d:"M13 18h8",key:"oe0vm4"}]],I0=f("ListTodo",Ws);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Us=[["path",{d:"M3 12h.01",key:"nlz23k"}],["path",{d:"M3 18h.01",key:"1tta3j"}],["path",{d:"M3 6h.01",key:"1rqtza"}],["path",{d:"M8 12h13",key:"1za7za"}],["path",{d:"M8 18h13",key:"1lx6n3"}],["path",{d:"M8 6h13",key:"ik3vkj"}]],H0=f("List",Us);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ys=[["path",{d:"M21 12a9 9 0 1 1-6.219-8.56",key:"13zald"}]],F0=f("LoaderCircle",Ys);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Xs=[["rect",{width:"18",height:"11",x:"3",y:"11",rx:"2",ry:"2",key:"1w4ew1"}],["path",{d:"M7 11V7a5 5 0 0 1 10 0v4",key:"fwvmzm"}]],V0=f("Lock",Xs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Zs=[["path",{d:"M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4",key:"1uf3rs"}],["polyline",{points:"16 17 21 12 16 7",key:"1gabdz"}],["line",{x1:"21",x2:"9",y1:"12",y2:"12",key:"1uyos4"}]],B0=f("LogOut",Zs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Gs=[["rect",{width:"20",height:"16",x:"2",y:"4",rx:"2",key:"18n3k1"}],["path",{d:"m22 7-8.97 5.7a1.94 1.94 0 0 1-2.06 0L2 7",key:"1ocrg3"}]],q0=f("Mail",Gs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ks=[["path",{d:"M20 10c0 4.993-5.539 10.193-7.399 11.799a1 1 0 0 1-1.202 0C9.539 20.193 4 14.993 4 10a8 8 0 0 1 16 0",key:"1r0f0z"}],["circle",{cx:"12",cy:"10",r:"3",key:"ilqhr7"}]],W0=f("MapPin",Ks);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Qs=[["polyline",{points:"15 3 21 3 21 9",key:"mznyad"}],["polyline",{points:"9 21 3 21 3 15",key:"1avn1i"}],["line",{x1:"21",x2:"14",y1:"3",y2:"10",key:"ota7mn"}],["line",{x1:"3",x2:"10",y1:"21",y2:"14",key:"1atl0r"}]],U0=f("Maximize2",Qs);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Js=[["line",{x1:"4",x2:"20",y1:"12",y2:"12",key:"1e0a9i"}],["line",{x1:"4",x2:"20",y1:"6",y2:"6",key:"1owob3"}],["line",{x1:"4",x2:"20",y1:"18",y2:"18",key:"yk5zj1"}]],Y0=f("Menu",Js);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ei=[["path",{d:"M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z",key:"1lielz"}],["path",{d:"M12 7v6",key:"lw1j43"}],["path",{d:"M9 10h6",key:"9gxzsh"}]],X0=f("MessageSquarePlus",ei);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ti=[["path",{d:"M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z",key:"1lielz"}]],Z0=f("MessageSquare",ti);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ni=[["line",{x1:"2",x2:"22",y1:"2",y2:"22",key:"a6p6uj"}],["path",{d:"M18.89 13.23A7.12 7.12 0 0 0 19 12v-2",key:"80xlxr"}],["path",{d:"M5 10v2a7 7 0 0 0 12 5",key:"p2k8kg"}],["path",{d:"M15 9.34V5a3 3 0 0 0-5.68-1.33",key:"1gzdoj"}],["path",{d:"M9 9v3a3 3 0 0 0 5.12 2.12",key:"r2i35w"}],["line",{x1:"12",x2:"12",y1:"19",y2:"22",key:"x3vr5v"}]],G0=f("MicOff",ni);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const oi=[["path",{d:"M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z",key:"131961"}],["path",{d:"M19 10v2a7 7 0 0 1-14 0v-2",key:"1vc78b"}],["line",{x1:"12",x2:"12",y1:"19",y2:"22",key:"x3vr5v"}]],K0=f("Mic",oi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ri=[["polyline",{points:"4 14 10 14 10 20",key:"11kfnr"}],["polyline",{points:"20 10 14 10 14 4",key:"rlmsce"}],["line",{x1:"14",x2:"21",y1:"10",y2:"3",key:"o5lafz"}],["line",{x1:"3",x2:"10",y1:"21",y2:"14",key:"1atl0r"}]],Q0=f("Minimize2",ri);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ai=[["path",{d:"M5 12h14",key:"1ays0h"}]],J0=f("Minus",ai);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const si=[["path",{d:"M18 8V6a2 2 0 0 0-2-2H4a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h8",key:"10dyio"}],["path",{d:"M10 19v-3.96 3.15",key:"1irgej"}],["path",{d:"M7 19h5",key:"qswx4l"}],["rect",{width:"6",height:"10",x:"16",y:"12",rx:"2",key:"1egngj"}]],e2=f("MonitorSmartphone",si);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ii=[["rect",{width:"20",height:"14",x:"2",y:"3",rx:"2",key:"48i651"}],["line",{x1:"8",x2:"16",y1:"21",y2:"21",key:"1svkeh"}],["line",{x1:"12",x2:"12",y1:"17",y2:"21",key:"vw1qmm"}]],t2=f("Monitor",ii);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ci=[["path",{d:"M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z",key:"a7tn18"}]],n2=f("Moon",ci);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const li=[["path",{d:"M4.037 4.688a.495.495 0 0 1 .651-.651l16 6.5a.5.5 0 0 1-.063.947l-6.124 1.58a2 2 0 0 0-1.438 1.435l-1.579 6.126a.5.5 0 0 1-.947.063z",key:"edeuup"}]],o2=f("MousePointer2",li);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const di=[["path",{d:"M13.4 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-7.4",key:"re6nr2"}],["path",{d:"M2 6h4",key:"aawbzj"}],["path",{d:"M2 10h4",key:"l0bgd4"}],["path",{d:"M2 14h4",key:"1gsvsf"}],["path",{d:"M2 18h4",key:"1bu2t1"}],["path",{d:"M21.378 5.626a1 1 0 1 0-3.004-3.004l-5.01 5.012a2 2 0 0 0-.506.854l-.837 2.87a.5.5 0 0 0 .62.62l2.87-.837a2 2 0 0 0 .854-.506z",key:"pqwjuv"}]],r2=f("NotebookPen",di);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ui=[["path",{d:"M11 21.73a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73z",key:"1a0edw"}],["path",{d:"M12 22V12",key:"d0xqtd"}],["polyline",{points:"3.29 7 12 12 20.71 7",key:"ousv84"}],["path",{d:"m7.5 4.27 9 5.15",key:"1c824w"}]],a2=f("Package",ui);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const fi=[["circle",{cx:"13.5",cy:"6.5",r:".5",fill:"currentColor",key:"1okk4w"}],["circle",{cx:"17.5",cy:"10.5",r:".5",fill:"currentColor",key:"f64h9f"}],["circle",{cx:"8.5",cy:"7.5",r:".5",fill:"currentColor",key:"fotxhn"}],["circle",{cx:"6.5",cy:"12.5",r:".5",fill:"currentColor",key:"qy21gx"}],["path",{d:"M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2z",key:"12rzf8"}]],s2=f("Palette",fi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const hi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M9 3v18",key:"fh3hqa"}],["path",{d:"m16 15-3-3 3-3",key:"14y99z"}]],i2=f("PanelLeftClose",hi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const pi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M9 3v18",key:"fh3hqa"}],["path",{d:"m14 9 3 3-3 3",key:"8010ee"}]],c2=f("PanelLeftOpen",pi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const yi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M15 3v18",key:"14nvp0"}],["path",{d:"m8 9 3 3-3 3",key:"12hl5m"}]],l2=f("PanelRightClose",yi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const mi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M15 3v18",key:"14nvp0"}],["path",{d:"m10 15-3-3 3-3",key:"1pgupc"}]],d2=f("PanelRightOpen",mi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const vi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M15 3v18",key:"14nvp0"}]],u2=f("PanelRight",vi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const gi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M3 9h18",key:"1pudct"}]],f2=f("PanelTop",gi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const xi=[["path",{d:"M13.234 20.252 21 12.3",key:"1cbrk9"}],["path",{d:"m16 6-8.414 8.586a2 2 0 0 0 0 2.828 2 2 0 0 0 2.828 0l8.414-8.586a4 4 0 0 0 0-5.656 4 4 0 0 0-5.656 0l-8.415 8.585a6 6 0 1 0 8.486 8.486",key:"1pkts6"}]],h2=f("Paperclip",xi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ki=[["rect",{x:"14",y:"4",width:"4",height:"16",rx:"1",key:"zuxfzm"}],["rect",{x:"6",y:"4",width:"4",height:"16",rx:"1",key:"1okwgv"}]],p2=f("Pause",ki);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const bi=[["path",{d:"M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z",key:"1a8usu"}],["path",{d:"m15 5 4 4",key:"1mk7zo"}]],y2=f("Pencil",bi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const wi=[["path",{d:"M12 17v5",key:"bb1du9"}],["path",{d:"M15 9.34V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H7.89",key:"znwnzq"}],["path",{d:"m2 2 20 20",key:"1ooewy"}],["path",{d:"M9 9v1.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h11",key:"c9qhm2"}]],m2=f("PinOff",wi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Mi=[["path",{d:"M12 17v5",key:"bb1du9"}],["path",{d:"M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z",key:"1nkz8b"}]],v2=f("Pin",Mi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const _i=[["polygon",{points:"6 3 20 12 6 21 6 3",key:"1oa8hb"}]],g2=f("Play",_i);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ci=[["path",{d:"M12 22v-5",key:"1ega77"}],["path",{d:"M9 8V2",key:"14iosj"}],["path",{d:"M15 8V2",key:"18g5xt"}],["path",{d:"M18 8v5a4 4 0 0 1-4 4h-4a4 4 0 0 1-4-4V8Z",key:"osxo6l"}]],x2=f("Plug",Ci);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ei=[["path",{d:"M5 12h14",key:"1ays0h"}],["path",{d:"M12 5v14",key:"s699le"}]],k2=f("Plus",Ei);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ni=[["path",{d:"M2 3h20",key:"91anmk"}],["path",{d:"M21 3v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V3",key:"2k9sn8"}],["path",{d:"m7 21 5-5 5 5",key:"bip4we"}]],b2=f("Presentation",Ni);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Si=[["rect",{width:"5",height:"5",x:"3",y:"3",rx:"1",key:"1tu5fj"}],["rect",{width:"5",height:"5",x:"16",y:"3",rx:"1",key:"1v8r4q"}],["rect",{width:"5",height:"5",x:"3",y:"16",rx:"1",key:"1x03jg"}],["path",{d:"M21 16h-3a2 2 0 0 0-2 2v3",key:"177gqh"}],["path",{d:"M21 21v.01",key:"ents32"}],["path",{d:"M12 7v3a2 2 0 0 1-2 2H7",key:"8crl2c"}],["path",{d:"M3 12h.01",key:"nlz23k"}],["path",{d:"M12 3h.01",key:"n36tog"}],["path",{d:"M12 16v.01",key:"133mhm"}],["path",{d:"M16 12h1",key:"1slzba"}],["path",{d:"M21 12v.01",key:"1lwtk9"}],["path",{d:"M12 21v-1",key:"1880an"}]],w2=f("QrCode",Si);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ai=[["path",{d:"M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8",key:"v9h5vc"}],["path",{d:"M21 3v5h-5",key:"1q7to0"}],["path",{d:"M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16",key:"3uifl3"}],["path",{d:"M8 16H3v5",key:"1cv678"}]],M2=f("RefreshCw",Ai);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ri=[["path",{d:"M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8",key:"1357e3"}],["path",{d:"M3 3v5h5",key:"1xhq8a"}]],_2=f("RotateCcw",Ri);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ti=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}],["path",{d:"M21 9H3",key:"1338ky"}],["path",{d:"M21 15H3",key:"9uk58r"}]],C2=f("Rows3",Ti);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Pi=[["path",{d:"M13 7 9 3 5 7l4 4",key:"vyckw6"}],["path",{d:"m17 11 4 4-4 4-4-4",key:"rchckc"}],["path",{d:"m8 12 4 4 6-6-4-4Z",key:"1sshf7"}],["path",{d:"m16 8 3-3",key:"x428zp"}],["path",{d:"M9 21a6 6 0 0 0-6-6",key:"1iajcf"}]],E2=f("Satellite",Pi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const $i=[["path",{d:"M15.2 3a2 2 0 0 1 1.4.6l3.8 3.8a2 2 0 0 1 .6 1.4V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z",key:"1c8476"}],["path",{d:"M17 21v-7a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v7",key:"1ydtos"}],["path",{d:"M7 3v4a1 1 0 0 0 1 1h7",key:"t51u73"}]],N2=f("Save",$i);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Oi=[["circle",{cx:"11",cy:"11",r:"8",key:"4ej97u"}],["path",{d:"m21 21-4.3-4.3",key:"1qie3q"}]],S2=f("Search",Oi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Di=[["path",{d:"M14.536 21.686a.5.5 0 0 0 .937-.024l6.5-19a.496.496 0 0 0-.635-.635l-19 6.5a.5.5 0 0 0-.024.937l7.93 3.18a2 2 0 0 1 1.112 1.11z",key:"1ffxy3"}],["path",{d:"m21.854 2.147-10.94 10.939",key:"12cjpa"}]],A2=f("Send",Di);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Li=[["path",{d:"M20 7h-9",key:"3s1dr2"}],["path",{d:"M14 17H5",key:"gfn3mx"}],["circle",{cx:"17",cy:"17",r:"3",key:"18b49y"}],["circle",{cx:"7",cy:"7",r:"3",key:"dfmy0x"}]],R2=f("Settings2",Li);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ji=[["path",{d:"M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z",key:"1qme2f"}],["circle",{cx:"12",cy:"12",r:"3",key:"1v7zrd"}]],T2=f("Settings",ji);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const zi=[["path",{d:"M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z",key:"oel41y"}],["path",{d:"M12 8v4",key:"1got3b"}],["path",{d:"M12 16h.01",key:"1drbdi"}]],P2=f("ShieldAlert",zi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ii=[["path",{d:"M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z",key:"oel41y"}],["path",{d:"m9 12 2 2 4-4",key:"dzmm74"}]],$2=f("ShieldCheck",Ii);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Hi=[["line",{x1:"21",x2:"14",y1:"4",y2:"4",key:"obuewd"}],["line",{x1:"10",x2:"3",y1:"4",y2:"4",key:"1q6298"}],["line",{x1:"21",x2:"12",y1:"12",y2:"12",key:"1iu8h1"}],["line",{x1:"8",x2:"3",y1:"12",y2:"12",key:"ntss68"}],["line",{x1:"21",x2:"16",y1:"20",y2:"20",key:"14d8ph"}],["line",{x1:"12",x2:"3",y1:"20",y2:"20",key:"m0wm8r"}],["line",{x1:"14",x2:"14",y1:"2",y2:"6",key:"14e1ph"}],["line",{x1:"8",x2:"8",y1:"10",y2:"14",key:"1i6ji0"}],["line",{x1:"16",x2:"16",y1:"18",y2:"22",key:"1lctlv"}]],O2=f("SlidersHorizontal",Hi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Fi=[["rect",{width:"14",height:"20",x:"5",y:"2",rx:"2",ry:"2",key:"1yt0o3"}],["path",{d:"M12 18h.01",key:"mhygvu"}]],D2=f("Smartphone",Fi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Vi=[["path",{d:"M9.937 15.5A2 2 0 0 0 8.5 14.063l-6.135-1.582a.5.5 0 0 1 0-.962L8.5 9.936A2 2 0 0 0 9.937 8.5l1.582-6.135a.5.5 0 0 1 .963 0L14.063 8.5A2 2 0 0 0 15.5 9.937l6.135 1.581a.5.5 0 0 1 0 .964L15.5 14.063a2 2 0 0 0-1.437 1.437l-1.582 6.135a.5.5 0 0 1-.963 0z",key:"4pj2yx"}],["path",{d:"M20 3v4",key:"1olli1"}],["path",{d:"M22 5h-4",key:"1gvqau"}],["path",{d:"M4 17v2",key:"vumght"}],["path",{d:"M5 18H3",key:"zchphs"}]],L2=f("Sparkles",Vi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Bi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",ry:"2",key:"1m3agn"}],["path",{d:"M9 17c2 0 2.8-1 2.8-2.8V10c0-2 1-3.3 3.2-3",key:"m1af9g"}],["path",{d:"M9 11.2h5.7",key:"3zgcl2"}]],j2=f("SquareFunction",Bi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const qi=[["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}]],z2=f("Square",qi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Wi=[["path",{d:"M8.34 8.34 2 9.27l5 4.87L5.82 21 12 17.77 18.18 21l-.59-3.43",key:"16m0ql"}],["path",{d:"M18.42 12.76 22 9.27l-6.91-1L12 2l-1.44 2.91",key:"1vt8nq"}],["line",{x1:"2",x2:"22",y1:"2",y2:"22",key:"a6p6uj"}]],I2=f("StarOff",Wi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ui=[["path",{d:"M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z",key:"r04s7s"}]],H2=f("Star",Ui);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Yi=[["circle",{cx:"12",cy:"12",r:"4",key:"4exip2"}],["path",{d:"M12 2v2",key:"tus03m"}],["path",{d:"M12 20v2",key:"1lh1kg"}],["path",{d:"m4.93 4.93 1.41 1.41",key:"149t6j"}],["path",{d:"m17.66 17.66 1.41 1.41",key:"ptbguv"}],["path",{d:"M2 12h2",key:"1t8f8n"}],["path",{d:"M20 12h2",key:"1q8mjw"}],["path",{d:"m6.34 17.66-1.41 1.41",key:"1m8zz5"}],["path",{d:"m19.07 4.93-1.41 1.41",key:"1shlcs"}]],F2=f("Sun",Yi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Xi=[["path",{d:"M9 3H5a2 2 0 0 0-2 2v4m6-6h10a2 2 0 0 1 2 2v4M9 3v18m0 0h10a2 2 0 0 0 2-2V9M9 21H5a2 2 0 0 1-2-2V9m0 0h18",key:"gugj83"}]],V2=f("Table2",Xi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Zi=[["path",{d:"M12 21v-6",key:"lihzve"}],["path",{d:"M12 9V3",key:"da5inc"}],["path",{d:"M3 15h18",key:"5xshup"}],["path",{d:"M3 9h18",key:"1pudct"}],["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}]],B2=f("TableCellsMerge",Zi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Gi=[["path",{d:"M12 15V9",key:"8c7uyn"}],["path",{d:"M3 15h18",key:"5xshup"}],["path",{d:"M3 9h18",key:"1pudct"}],["rect",{width:"18",height:"18",x:"3",y:"3",rx:"2",key:"afitv7"}]],q2=f("TableCellsSplit",Gi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ki=[["rect",{width:"10",height:"14",x:"3",y:"8",rx:"2",key:"1vrsiq"}],["path",{d:"M5 4a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2h-2.4",key:"1j4zmg"}],["path",{d:"M8 18h.01",key:"lrp35t"}]],W2=f("TabletSmartphone",Ki);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Qi=[["path",{d:"M12.586 2.586A2 2 0 0 0 11.172 2H4a2 2 0 0 0-2 2v7.172a2 2 0 0 0 .586 1.414l8.704 8.704a2.426 2.426 0 0 0 3.42 0l6.58-6.58a2.426 2.426 0 0 0 0-3.42z",key:"vktsd0"}],["circle",{cx:"7.5",cy:"7.5",r:".5",fill:"currentColor",key:"kqv944"}]],U2=f("Tag",Qi);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Ji=[["circle",{cx:"12",cy:"12",r:"10",key:"1mglay"}],["circle",{cx:"12",cy:"12",r:"6",key:"1vlfrh"}],["circle",{cx:"12",cy:"12",r:"2",key:"1c9p78"}]],Y2=f("Target",Ji);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ec=[["polyline",{points:"4 17 10 11 4 5",key:"akl6gq"}],["line",{x1:"12",x2:"20",y1:"19",y2:"19",key:"q2wloq"}]],X2=f("Terminal",ec);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const tc=[["rect",{width:"20",height:"12",x:"2",y:"6",rx:"6",ry:"6",key:"f2vt7d"}],["circle",{cx:"8",cy:"12",r:"2",key:"1nvbw3"}]],Z2=f("ToggleLeft",tc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const nc=[["rect",{width:"20",height:"12",x:"2",y:"6",rx:"6",ry:"6",key:"f2vt7d"}],["circle",{cx:"16",cy:"12",r:"2",key:"4ma0v8"}]],G2=f("ToggleRight",nc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const oc=[["path",{d:"M3 6h18",key:"d0wm0j"}],["path",{d:"M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6",key:"4alrt4"}],["path",{d:"M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2",key:"v07s0e"}],["line",{x1:"10",x2:"10",y1:"11",y2:"17",key:"1uufr5"}],["line",{x1:"14",x2:"14",y1:"11",y2:"17",key:"xtxkd"}]],K2=f("Trash2",oc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const rc=[["polyline",{points:"22 17 13.5 8.5 8.5 13.5 2 7",key:"1r2t7k"}],["polyline",{points:"16 17 22 17 22 11",key:"11uiuu"}]],Q2=f("TrendingDown",rc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ac=[["polyline",{points:"22 7 13.5 15.5 8.5 10.5 2 17",key:"126l90"}],["polyline",{points:"16 7 22 7 22 13",key:"kwv8wd"}]],J2=f("TrendingUp",ac);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const sc=[["path",{d:"m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3",key:"wmoenq"}],["path",{d:"M12 9v4",key:"juzpu7"}],["path",{d:"M12 17h.01",key:"p32p05"}]],ef=f("TriangleAlert",sc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const ic=[["polyline",{points:"4 7 4 4 20 4 20 7",key:"1nosan"}],["line",{x1:"9",x2:"15",y1:"20",y2:"20",key:"swin9y"}],["line",{x1:"12",x2:"12",y1:"4",y2:"20",key:"1tx1rr"}]],tf=f("Type",ic);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const cc=[["path",{d:"M6 4v6a6 6 0 0 0 12 0V4",key:"9kb039"}],["line",{x1:"4",x2:"20",y1:"20",y2:"20",key:"nun2al"}]],nf=f("Underline",cc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const lc=[["path",{d:"M9 14 4 9l5-5",key:"102s5s"}],["path",{d:"M4 9h10.5a5.5 5.5 0 0 1 5.5 5.5a5.5 5.5 0 0 1-5.5 5.5H11",key:"f3b9sd"}]],of=f("Undo2",lc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const dc=[["path",{d:"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4",key:"ih7n3h"}],["polyline",{points:"17 8 12 3 7 8",key:"t8dd8p"}],["line",{x1:"12",x2:"12",y1:"3",y2:"15",key:"widbto"}]],rf=f("Upload",dc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const uc=[["path",{d:"M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2",key:"975kel"}],["circle",{cx:"12",cy:"7",r:"4",key:"17ys0d"}]],af=f("User",uc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const fc=[["path",{d:"M18 21a8 8 0 0 0-16 0",key:"3ypg7q"}],["circle",{cx:"10",cy:"8",r:"5",key:"o932ke"}],["path",{d:"M22 20c0-3.37-2-6.5-4-8a5 5 0 0 0-.45-8.3",key:"10s06x"}]],sf=f("UsersRound",fc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const hc=[["path",{d:"M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2",key:"1yyitq"}],["circle",{cx:"9",cy:"7",r:"4",key:"nufk8"}],["path",{d:"M22 21v-2a4 4 0 0 0-3-3.87",key:"kshegd"}],["path",{d:"M16 3.13a4 4 0 0 1 0 7.75",key:"1da9ce"}]],cf=f("Users",hc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const pc=[["path",{d:"M11 4.702a.705.705 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.705.705 0 0 0 11 19.298z",key:"uqj9uw"}],["path",{d:"M16 9a5 5 0 0 1 0 6",key:"1q6k2b"}],["path",{d:"M19.364 18.364a9 9 0 0 0 0-12.728",key:"ijwkga"}]],lf=f("Volume2",pc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const yc=[["path",{d:"M11 4.702a.705.705 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.705.705 0 0 0 11 19.298z",key:"uqj9uw"}],["line",{x1:"22",x2:"16",y1:"9",y2:"15",key:"1ewh16"}],["line",{x1:"16",x2:"22",y1:"9",y2:"15",key:"5ykzw1"}]],df=f("VolumeX",yc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const mc=[["path",{d:"m21.64 3.64-1.28-1.28a1.21 1.21 0 0 0-1.72 0L2.36 18.64a1.21 1.21 0 0 0 0 1.72l1.28 1.28a1.2 1.2 0 0 0 1.72 0L21.64 5.36a1.2 1.2 0 0 0 0-1.72",key:"ul74o6"}],["path",{d:"m14 7 3 3",key:"1r5n42"}],["path",{d:"M5 6v4",key:"ilb8ba"}],["path",{d:"M19 14v4",key:"blhpug"}],["path",{d:"M10 2v2",key:"7u0qdc"}],["path",{d:"M7 8H3",key:"zfb6yr"}],["path",{d:"M21 16h-4",key:"1cnmox"}],["path",{d:"M11 3H9",key:"1obp7u"}]],uf=f("WandSparkles",mc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const vc=[["circle",{cx:"12",cy:"4.5",r:"2.5",key:"r5ysbb"}],["path",{d:"m10.2 6.3-3.9 3.9",key:"1nzqf6"}],["circle",{cx:"4.5",cy:"12",r:"2.5",key:"jydg6v"}],["path",{d:"M7 12h10",key:"b7w52i"}],["circle",{cx:"19.5",cy:"12",r:"2.5",key:"1piiel"}],["path",{d:"m13.8 17.7 3.9-3.9",key:"1wyg1y"}],["circle",{cx:"12",cy:"19.5",r:"2.5",key:"13o1pw"}]],ff=f("Waypoints",vc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const gc=[["path",{d:"M12 20h.01",key:"zekei9"}],["path",{d:"M2 8.82a15 15 0 0 1 20 0",key:"dnpr2z"}],["path",{d:"M5 12.859a10 10 0 0 1 14 0",key:"1x1e6c"}],["path",{d:"M8.5 16.429a5 5 0 0 1 7 0",key:"1bycff"}]],hf=f("Wifi",gc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const xc=[["rect",{width:"8",height:"8",x:"3",y:"3",rx:"2",key:"by2w9f"}],["path",{d:"M7 11v4a2 2 0 0 0 2 2h4",key:"xkn7yn"}],["rect",{width:"8",height:"8",x:"13",y:"13",rx:"2",key:"1cgmvn"}]],pf=f("Workflow",xc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const kc=[["path",{d:"M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z",key:"cbrjhi"}]],yf=f("Wrench",kc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const bc=[["path",{d:"M18 6 6 18",key:"1bl5f8"}],["path",{d:"m6 6 12 12",key:"d8bk6v"}]],mf=f("X",bc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const wc=[["path",{d:"M4 14a1 1 0 0 1-.78-1.63l9.9-10.2a.5.5 0 0 1 .86.46l-1.92 6.02A1 1 0 0 0 13 10h7a1 1 0 0 1 .78 1.63l-9.9 10.2a.5.5 0 0 1-.86-.46l1.92-6.02A1 1 0 0 0 11 14z",key:"1xq2db"}]],vf=f("Zap",wc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const Mc=[["circle",{cx:"11",cy:"11",r:"8",key:"4ej97u"}],["line",{x1:"21",x2:"16.65",y1:"21",y2:"16.65",key:"13gj7c"}],["line",{x1:"11",x2:"11",y1:"8",y2:"14",key:"1vmskp"}],["line",{x1:"8",x2:"14",y1:"11",y2:"11",key:"durymu"}]],gf=f("ZoomIn",Mc);/**
 * @license lucide-react v0.474.0 - ISC
 *
 * This source code is licensed under the ISC license.
 * See the LICENSE file in the root directory of this source tree.
 */const _c=[["circle",{cx:"11",cy:"11",r:"8",key:"4ej97u"}],["line",{x1:"21",x2:"16.65",y1:"21",y2:"16.65",key:"13gj7c"}],["line",{x1:"8",x2:"14",y1:"11",y2:"11",key:"durymu"}]],xf=f("ZoomOut",_c);function Q(e,t,{checkForDefaultPrevented:n=!0}={}){return function(r){if(e==null||e(r),n===!1||!r.defaultPrevented)return t==null?void 0:t(r)}}function _n(e,t){if(typeof e=="function")return e(t);e!=null&&(e.current=t)}function Qn(...e){return t=>{let n=!1;const o=e.map(r=>{const a=_n(r,t);return!n&&typeof a=="function"&&(n=!0),a});if(n)return()=>{for(let r=0;r<o.length;r++){const a=o[r];typeof a=="function"?a():_n(e[r],null)}}}}function de(...e){return d.useCallback(Qn(...e),e)}function Cc(e,t){const n=d.createContext(t),o=a=>{const{children:i,...c}=a,u=d.useMemo(()=>c,Object.values(c));return _.jsx(n.Provider,{value:u,children:i})};o.displayName=e+"Provider";function r(a){const i=d.useContext(n);if(i)return i;if(t!==void 0)return t;throw new Error(`\`${a}\` must be used within \`${e}\``)}return[o,r]}function Qt(e,t=[]){let n=[];function o(a,i){const c=d.createContext(i),u=n.length;n=[...n,i];const l=s=>{var v;const{scope:p,children:y,...g}=s,m=((v=p==null?void 0:p[e])==null?void 0:v[u])||c,x=d.useMemo(()=>g,Object.values(g));return _.jsx(m.Provider,{value:x,children:y})};l.displayName=a+"Provider";function h(s,p){var m;const y=((m=p==null?void 0:p[e])==null?void 0:m[u])||c,g=d.useContext(y);if(g)return g;if(i!==void 0)return i;throw new Error(`\`${s}\` must be used within \`${a}\``)}return[l,h]}const r=()=>{const a=n.map(i=>d.createContext(i));return function(c){const u=(c==null?void 0:c[e])||a;return d.useMemo(()=>({[`__scope${e}`]:{...c,[e]:u}}),[c,u])}};return r.scopeName=e,[o,Ec(r,...t)]}function Ec(...e){const t=e[0];if(e.length===1)return t;const n=()=>{const o=e.map(r=>({useScope:r(),scopeName:r.scopeName}));return function(a){const i=o.reduce((c,{useScope:u,scopeName:l})=>{const s=u(a)[`__scope${l}`];return{...c,...s}},{});return d.useMemo(()=>({[`__scope${t.scopeName}`]:i}),[i])}};return n.scopeName=t.scopeName,n}var Ce=globalThis!=null&&globalThis.document?d.useLayoutEffect:()=>{},Nc=Zn[" useId ".trim().toString()]||(()=>{}),Sc=0;function pt(e){const[t,n]=d.useState(Nc());return Ce(()=>{n(o=>o??String(Sc++))},[e]),e||(t?`radix-${t}`:"")}var Ac=Zn[" useInsertionEffect ".trim().toString()]||Ce;function Jn({prop:e,defaultProp:t,onChange:n=()=>{},caller:o}){const[r,a,i]=Rc({defaultProp:t,onChange:n}),c=e!==void 0,u=c?e:r;{const h=d.useRef(e!==void 0);d.useEffect(()=>{const s=h.current;s!==c&&console.warn(`${o} is changing from ${s?"controlled":"uncontrolled"} to ${c?"controlled":"uncontrolled"}. Components should not switch from controlled to uncontrolled (or vice versa). Decide between using a controlled or uncontrolled value for the lifetime of the component.`),h.current=c},[c,o])}const l=d.useCallback(h=>{var s;if(c){const p=Tc(h)?h(e):h;p!==e&&((s=i.current)==null||s.call(i,p))}else a(h)},[c,e,a,i]);return[u,l]}function Rc({defaultProp:e,onChange:t}){const[n,o]=d.useState(e),r=d.useRef(n),a=d.useRef(t);return Ac(()=>{a.current=t},[t]),d.useEffect(()=>{var i;r.current!==n&&((i=a.current)==null||i.call(a,n),r.current=n)},[n,r]),[n,o,a]}function Tc(e){return typeof e=="function"}function eo(e){const t=Pc(e),n=d.forwardRef((o,r)=>{const{children:a,...i}=o,c=d.Children.toArray(a),u=c.find(Oc);if(u){const l=u.props.children,h=c.map(s=>s===u?d.Children.count(l)>1?d.Children.only(null):d.isValidElement(l)?l.props.children:null:s);return _.jsx(t,{...i,ref:r,children:d.isValidElement(l)?d.cloneElement(l,void 0,h):null})}return _.jsx(t,{...i,ref:r,children:a})});return n.displayName=`${e}.Slot`,n}function Pc(e){const t=d.forwardRef((n,o)=>{const{children:r,...a}=n;if(d.isValidElement(r)){const i=Lc(r),c=Dc(a,r.props);return r.type!==d.Fragment&&(c.ref=o?Qn(o,i):i),d.cloneElement(r,c)}return d.Children.count(r)>1?d.Children.only(null):null});return t.displayName=`${e}.SlotClone`,t}var to=Symbol("radix.slottable");function $c(e){const t=({children:n})=>_.jsx(_.Fragment,{children:n});return t.displayName=`${e}.Slottable`,t.__radixId=to,t}function Oc(e){return d.isValidElement(e)&&typeof e.type=="function"&&"__radixId"in e.type&&e.type.__radixId===to}function Dc(e,t){const n={...t};for(const o in t){const r=e[o],a=t[o];/^on[A-Z]/.test(o)?r&&a?n[o]=(...c)=>{const u=a(...c);return r(...c),u}:r&&(n[o]=r):o==="style"?n[o]={...r,...a}:o==="className"&&(n[o]=[r,a].filter(Boolean).join(" "))}return{...e,...n}}function Lc(e){var o,r;let t=(o=Object.getOwnPropertyDescriptor(e.props,"ref"))==null?void 0:o.get,n=t&&"isReactWarning"in t&&t.isReactWarning;return n?e.ref:(t=(r=Object.getOwnPropertyDescriptor(e,"ref"))==null?void 0:r.get,n=t&&"isReactWarning"in t&&t.isReactWarning,n?e.props.ref:e.props.ref||e.ref)}var jc=["a","button","div","form","h2","h3","img","input","label","li","nav","ol","p","select","span","svg","ul"],J=jc.reduce((e,t)=>{const n=eo(`Primitive.${t}`),o=d.forwardRef((r,a)=>{const{asChild:i,...c}=r,u=i?n:t;return typeof window<"u"&&(window[Symbol.for("radix-ui")]=!0),_.jsx(u,{...c,ref:a})});return o.displayName=`Primitive.${t}`,{...e,[t]:o}},{});function zc(e,t){e&&Gn.flushSync(()=>e.dispatchEvent(t))}function Ue(e){const t=d.useRef(e);return d.useEffect(()=>{t.current=e}),d.useMemo(()=>(...n)=>{var o;return(o=t.current)==null?void 0:o.call(t,...n)},[])}function Ic(e,t=globalThis==null?void 0:globalThis.document){const n=Ue(e);d.useEffect(()=>{const o=r=>{r.key==="Escape"&&n(r)};return t.addEventListener("keydown",o,{capture:!0}),()=>t.removeEventListener("keydown",o,{capture:!0})},[n,t])}var Hc="DismissableLayer",Wt="dismissableLayer.update",Fc="dismissableLayer.pointerDownOutside",Vc="dismissableLayer.focusOutside",Cn,no=d.createContext({layers:new Set,layersWithOutsidePointerEventsDisabled:new Set,branches:new Set}),Jt=d.forwardRef((e,t)=>{const{disableOutsidePointerEvents:n=!1,onEscapeKeyDown:o,onPointerDownOutside:r,onFocusOutside:a,onInteractOutside:i,onDismiss:c,...u}=e,l=d.useContext(no),[h,s]=d.useState(null),p=(h==null?void 0:h.ownerDocument)??(globalThis==null?void 0:globalThis.document),[,y]=d.useState({}),g=de(t,E=>s(E)),m=Array.from(l.layers),[x]=[...l.layersWithOutsidePointerEventsDisabled].slice(-1),v=m.indexOf(x),k=h?m.indexOf(h):-1,M=l.layersWithOutsidePointerEventsDisabled.size>0,w=k>=v,C=Wc(E=>{const $=E.target,z=[...l.branches].some(D=>D.contains($));!w||z||(r==null||r(E),i==null||i(E),E.defaultPrevented||c==null||c())},p),N=Uc(E=>{const $=E.target;[...l.branches].some(D=>D.contains($))||(a==null||a(E),i==null||i(E),E.defaultPrevented||c==null||c())},p);return Ic(E=>{k===l.layers.size-1&&(o==null||o(E),!E.defaultPrevented&&c&&(E.preventDefault(),c()))},p),d.useEffect(()=>{if(h)return n&&(l.layersWithOutsidePointerEventsDisabled.size===0&&(Cn=p.body.style.pointerEvents,p.body.style.pointerEvents="none"),l.layersWithOutsidePointerEventsDisabled.add(h)),l.layers.add(h),En(),()=>{n&&l.layersWithOutsidePointerEventsDisabled.size===1&&(p.body.style.pointerEvents=Cn)}},[h,p,n,l]),d.useEffect(()=>()=>{h&&(l.layers.delete(h),l.layersWithOutsidePointerEventsDisabled.delete(h),En())},[h,l]),d.useEffect(()=>{const E=()=>y({});return document.addEventListener(Wt,E),()=>document.removeEventListener(Wt,E)},[]),_.jsx(J.div,{...u,ref:g,style:{pointerEvents:M?w?"auto":"none":void 0,...e.style},onFocusCapture:Q(e.onFocusCapture,N.onFocusCapture),onBlurCapture:Q(e.onBlurCapture,N.onBlurCapture),onPointerDownCapture:Q(e.onPointerDownCapture,C.onPointerDownCapture)})});Jt.displayName=Hc;var Bc="DismissableLayerBranch",qc=d.forwardRef((e,t)=>{const n=d.useContext(no),o=d.useRef(null),r=de(t,o);return d.useEffect(()=>{const a=o.current;if(a)return n.branches.add(a),()=>{n.branches.delete(a)}},[n.branches]),_.jsx(J.div,{...e,ref:r})});qc.displayName=Bc;function Wc(e,t=globalThis==null?void 0:globalThis.document){const n=Ue(e),o=d.useRef(!1),r=d.useRef(()=>{});return d.useEffect(()=>{const a=c=>{if(c.target&&!o.current){let u=function(){oo(Fc,n,l,{discrete:!0})};const l={originalEvent:c};c.pointerType==="touch"?(t.removeEventListener("click",r.current),r.current=u,t.addEventListener("click",r.current,{once:!0})):u()}else t.removeEventListener("click",r.current);o.current=!1},i=window.setTimeout(()=>{t.addEventListener("pointerdown",a)},0);return()=>{window.clearTimeout(i),t.removeEventListener("pointerdown",a),t.removeEventListener("click",r.current)}},[t,n]),{onPointerDownCapture:()=>o.current=!0}}function Uc(e,t=globalThis==null?void 0:globalThis.document){const n=Ue(e),o=d.useRef(!1);return d.useEffect(()=>{const r=a=>{a.target&&!o.current&&oo(Vc,n,{originalEvent:a},{discrete:!1})};return t.addEventListener("focusin",r),()=>t.removeEventListener("focusin",r)},[t,n]),{onFocusCapture:()=>o.current=!0,onBlurCapture:()=>o.current=!1}}function En(){const e=new CustomEvent(Wt);document.dispatchEvent(e)}function oo(e,t,n,{discrete:o}){const r=n.originalEvent.target,a=new CustomEvent(e,{bubbles:!1,cancelable:!0,detail:n});t&&r.addEventListener(e,t,{once:!0}),o?zc(r,a):r.dispatchEvent(a)}var Ot="focusScope.autoFocusOnMount",Dt="focusScope.autoFocusOnUnmount",Nn={bubbles:!1,cancelable:!0},Yc="FocusScope",ro=d.forwardRef((e,t)=>{const{loop:n=!1,trapped:o=!1,onMountAutoFocus:r,onUnmountAutoFocus:a,...i}=e,[c,u]=d.useState(null),l=Ue(r),h=Ue(a),s=d.useRef(null),p=de(t,m=>u(m)),y=d.useRef({paused:!1,pause(){this.paused=!0},resume(){this.paused=!1}}).current;d.useEffect(()=>{if(o){let m=function(M){if(y.paused||!c)return;const w=M.target;c.contains(w)?s.current=w:_e(s.current,{select:!0})},x=function(M){if(y.paused||!c)return;const w=M.relatedTarget;w!==null&&(c.contains(w)||_e(s.current,{select:!0}))},v=function(M){if(document.activeElement===document.body)for(const C of M)C.removedNodes.length>0&&_e(c)};document.addEventListener("focusin",m),document.addEventListener("focusout",x);const k=new MutationObserver(v);return c&&k.observe(c,{childList:!0,subtree:!0}),()=>{document.removeEventListener("focusin",m),document.removeEventListener("focusout",x),k.disconnect()}}},[o,c,y.paused]),d.useEffect(()=>{if(c){An.add(y);const m=document.activeElement;if(!c.contains(m)){const v=new CustomEvent(Ot,Nn);c.addEventListener(Ot,l),c.dispatchEvent(v),v.defaultPrevented||(Xc(Jc(ao(c)),{select:!0}),document.activeElement===m&&_e(c))}return()=>{c.removeEventListener(Ot,l),setTimeout(()=>{const v=new CustomEvent(Dt,Nn);c.addEventListener(Dt,h),c.dispatchEvent(v),v.defaultPrevented||_e(m??document.body,{select:!0}),c.removeEventListener(Dt,h),An.remove(y)},0)}}},[c,l,h,y]);const g=d.useCallback(m=>{if(!n&&!o||y.paused)return;const x=m.key==="Tab"&&!m.altKey&&!m.ctrlKey&&!m.metaKey,v=document.activeElement;if(x&&v){const k=m.currentTarget,[M,w]=Zc(k);M&&w?!m.shiftKey&&v===w?(m.preventDefault(),n&&_e(M,{select:!0})):m.shiftKey&&v===M&&(m.preventDefault(),n&&_e(w,{select:!0})):v===k&&m.preventDefault()}},[n,o,y.paused]);return _.jsx(J.div,{tabIndex:-1,...i,ref:p,onKeyDown:g})});ro.displayName=Yc;function Xc(e,{select:t=!1}={}){const n=document.activeElement;for(const o of e)if(_e(o,{select:t}),document.activeElement!==n)return}function Zc(e){const t=ao(e),n=Sn(t,e),o=Sn(t.reverse(),e);return[n,o]}function ao(e){const t=[],n=document.createTreeWalker(e,NodeFilter.SHOW_ELEMENT,{acceptNode:o=>{const r=o.tagName==="INPUT"&&o.type==="hidden";return o.disabled||o.hidden||r?NodeFilter.FILTER_SKIP:o.tabIndex>=0?NodeFilter.FILTER_ACCEPT:NodeFilter.FILTER_SKIP}});for(;n.nextNode();)t.push(n.currentNode);return t}function Sn(e,t){for(const n of e)if(!Gc(n,{upTo:t}))return n}function Gc(e,{upTo:t}){if(getComputedStyle(e).visibility==="hidden")return!0;for(;e;){if(t!==void 0&&e===t)return!1;if(getComputedStyle(e).display==="none")return!0;e=e.parentElement}return!1}function Kc(e){return e instanceof HTMLInputElement&&"select"in e}function _e(e,{select:t=!1}={}){if(e&&e.focus){const n=document.activeElement;e.focus({preventScroll:!0}),e!==n&&Kc(e)&&t&&e.select()}}var An=Qc();function Qc(){let e=[];return{add(t){const n=e[0];t!==n&&(n==null||n.pause()),e=Rn(e,t),e.unshift(t)},remove(t){var n;e=Rn(e,t),(n=e[0])==null||n.resume()}}}function Rn(e,t){const n=[...e],o=n.indexOf(t);return o!==-1&&n.splice(o,1),n}function Jc(e){return e.filter(t=>t.tagName!=="A")}var el="Portal",en=d.forwardRef((e,t)=>{var c;const{container:n,...o}=e,[r,a]=d.useState(!1);Ce(()=>a(!0),[]);const i=n||r&&((c=globalThis==null?void 0:globalThis.document)==null?void 0:c.body);return i?Xn.createPortal(_.jsx(J.div,{...o,ref:t}),i):null});en.displayName=el;function tl(e,t){return d.useReducer((n,o)=>t[n][o]??n,e)}var Ze=e=>{const{present:t,children:n}=e,o=nl(t),r=typeof n=="function"?n({present:o.isPresent}):d.Children.only(n),a=de(o.ref,ol(r));return typeof n=="function"||o.isPresent?d.cloneElement(r,{ref:a}):null};Ze.displayName="Presence";function nl(e){const[t,n]=d.useState(),o=d.useRef(null),r=d.useRef(e),a=d.useRef("none"),i=e?"mounted":"unmounted",[c,u]=tl(i,{mounted:{UNMOUNT:"unmounted",ANIMATION_OUT:"unmountSuspended"},unmountSuspended:{MOUNT:"mounted",ANIMATION_END:"unmounted"},unmounted:{MOUNT:"mounted"}});return d.useEffect(()=>{const l=ct(o.current);a.current=c==="mounted"?l:"none"},[c]),Ce(()=>{const l=o.current,h=r.current;if(h!==e){const p=a.current,y=ct(l);e?u("MOUNT"):y==="none"||(l==null?void 0:l.display)==="none"?u("UNMOUNT"):u(h&&p!==y?"ANIMATION_OUT":"UNMOUNT"),r.current=e}},[e,u]),Ce(()=>{if(t){let l;const h=t.ownerDocument.defaultView??window,s=y=>{const m=ct(o.current).includes(CSS.escape(y.animationName));if(y.target===t&&m&&(u("ANIMATION_END"),!r.current)){const x=t.style.animationFillMode;t.style.animationFillMode="forwards",l=h.setTimeout(()=>{t.style.animationFillMode==="forwards"&&(t.style.animationFillMode=x)})}},p=y=>{y.target===t&&(a.current=ct(o.current))};return t.addEventListener("animationstart",p),t.addEventListener("animationcancel",s),t.addEventListener("animationend",s),()=>{h.clearTimeout(l),t.removeEventListener("animationstart",p),t.removeEventListener("animationcancel",s),t.removeEventListener("animationend",s)}}else u("ANIMATION_END")},[t,u]),{isPresent:["mounted","unmountSuspended"].includes(c),ref:d.useCallback(l=>{o.current=l?getComputedStyle(l):null,n(l)},[])}}function ct(e){return(e==null?void 0:e.animationName)||"none"}function ol(e){var o,r;let t=(o=Object.getOwnPropertyDescriptor(e.props,"ref"))==null?void 0:o.get,n=t&&"isReactWarning"in t&&t.isReactWarning;return n?e.ref:(t=(r=Object.getOwnPropertyDescriptor(e,"ref"))==null?void 0:r.get,n=t&&"isReactWarning"in t&&t.isReactWarning,n?e.props.ref:e.props.ref||e.ref)}var Lt=0;function rl(){d.useEffect(()=>{const e=document.querySelectorAll("[data-radix-focus-guard]");return document.body.insertAdjacentElement("afterbegin",e[0]??Tn()),document.body.insertAdjacentElement("beforeend",e[1]??Tn()),Lt++,()=>{Lt===1&&document.querySelectorAll("[data-radix-focus-guard]").forEach(t=>t.remove()),Lt--}},[])}function Tn(){const e=document.createElement("span");return e.setAttribute("data-radix-focus-guard",""),e.tabIndex=0,e.style.outline="none",e.style.opacity="0",e.style.position="fixed",e.style.pointerEvents="none",e}var he=function(){return he=Object.assign||function(t){for(var n,o=1,r=arguments.length;o<r;o++){n=arguments[o];for(var a in n)Object.prototype.hasOwnProperty.call(n,a)&&(t[a]=n[a])}return t},he.apply(this,arguments)};function so(e,t){var n={};for(var o in e)Object.prototype.hasOwnProperty.call(e,o)&&t.indexOf(o)<0&&(n[o]=e[o]);if(e!=null&&typeof Object.getOwnPropertySymbols=="function")for(var r=0,o=Object.getOwnPropertySymbols(e);r<o.length;r++)t.indexOf(o[r])<0&&Object.prototype.propertyIsEnumerable.call(e,o[r])&&(n[o[r]]=e[o[r]]);return n}function al(e,t,n){if(n||arguments.length===2)for(var o=0,r=t.length,a;o<r;o++)(a||!(o in t))&&(a||(a=Array.prototype.slice.call(t,0,o)),a[o]=t[o]);return e.concat(a||Array.prototype.slice.call(t))}var yt="right-scroll-bar-position",mt="width-before-scroll-bar",sl="with-scroll-bars-hidden",il="--removed-body-scroll-bar-size";function jt(e,t){return typeof e=="function"?e(t):e&&(e.current=t),e}function cl(e,t){var n=d.useState(function(){return{value:e,callback:t,facade:{get current(){return n.value},set current(o){var r=n.value;r!==o&&(n.value=o,n.callback(o,r))}}}})[0];return n.callback=t,n.facade}var ll=typeof window<"u"?d.useLayoutEffect:d.useEffect,Pn=new WeakMap;function dl(e,t){var n=cl(null,function(o){return e.forEach(function(r){return jt(r,o)})});return ll(function(){var o=Pn.get(n);if(o){var r=new Set(o),a=new Set(e),i=n.current;r.forEach(function(c){a.has(c)||jt(c,null)}),a.forEach(function(c){r.has(c)||jt(c,i)})}Pn.set(n,e)},[e]),n}function ul(e){return e}function fl(e,t){t===void 0&&(t=ul);var n=[],o=!1,r={read:function(){if(o)throw new Error("Sidecar: could not `read` from an `assigned` medium. `read` could be used only with `useMedium`.");return n.length?n[n.length-1]:e},useMedium:function(a){var i=t(a,o);return n.push(i),function(){n=n.filter(function(c){return c!==i})}},assignSyncMedium:function(a){for(o=!0;n.length;){var i=n;n=[],i.forEach(a)}n={push:function(c){return a(c)},filter:function(){return n}}},assignMedium:function(a){o=!0;var i=[];if(n.length){var c=n;n=[],c.forEach(a),i=n}var u=function(){var h=i;i=[],h.forEach(a)},l=function(){return Promise.resolve().then(u)};l(),n={push:function(h){i.push(h),l()},filter:function(h){return i=i.filter(h),n}}}};return r}function hl(e){e===void 0&&(e={});var t=fl(null);return t.options=he({async:!0,ssr:!1},e),t}var io=function(e){var t=e.sideCar,n=so(e,["sideCar"]);if(!t)throw new Error("Sidecar: please provide `sideCar` property to import the right car");var o=t.read();if(!o)throw new Error("Sidecar medium not found");return d.createElement(o,he({},n))};io.isSideCarExport=!0;function pl(e,t){return e.useMedium(t),io}var co=hl(),zt=function(){},Mt=d.forwardRef(function(e,t){var n=d.useRef(null),o=d.useState({onScrollCapture:zt,onWheelCapture:zt,onTouchMoveCapture:zt}),r=o[0],a=o[1],i=e.forwardProps,c=e.children,u=e.className,l=e.removeScrollBar,h=e.enabled,s=e.shards,p=e.sideCar,y=e.noRelative,g=e.noIsolation,m=e.inert,x=e.allowPinchZoom,v=e.as,k=v===void 0?"div":v,M=e.gapMode,w=so(e,["forwardProps","children","className","removeScrollBar","enabled","shards","sideCar","noRelative","noIsolation","inert","allowPinchZoom","as","gapMode"]),C=p,N=dl([n,t]),E=he(he({},w),r);return d.createElement(d.Fragment,null,h&&d.createElement(C,{sideCar:co,removeScrollBar:l,shards:s,noRelative:y,noIsolation:g,inert:m,setCallbacks:a,allowPinchZoom:!!x,lockRef:n,gapMode:M}),i?d.cloneElement(d.Children.only(c),he(he({},E),{ref:N})):d.createElement(k,he({},E,{className:u,ref:N}),c))});Mt.defaultProps={enabled:!0,removeScrollBar:!0,inert:!1};Mt.classNames={fullWidth:mt,zeroRight:yt};var yl=function(){if(typeof __webpack_nonce__<"u")return __webpack_nonce__};function ml(){if(!document)return null;var e=document.createElement("style");e.type="text/css";var t=yl();return t&&e.setAttribute("nonce",t),e}function vl(e,t){e.styleSheet?e.styleSheet.cssText=t:e.appendChild(document.createTextNode(t))}function gl(e){var t=document.head||document.getElementsByTagName("head")[0];t.appendChild(e)}var xl=function(){var e=0,t=null;return{add:function(n){e==0&&(t=ml())&&(vl(t,n),gl(t)),e++},remove:function(){e--,!e&&t&&(t.parentNode&&t.parentNode.removeChild(t),t=null)}}},kl=function(){var e=xl();return function(t,n){d.useEffect(function(){return e.add(t),function(){e.remove()}},[t&&n])}},lo=function(){var e=kl(),t=function(n){var o=n.styles,r=n.dynamic;return e(o,r),null};return t},bl={left:0,top:0,right:0,gap:0},It=function(e){return parseInt(e||"",10)||0},wl=function(e){var t=window.getComputedStyle(document.body),n=t[e==="padding"?"paddingLeft":"marginLeft"],o=t[e==="padding"?"paddingTop":"marginTop"],r=t[e==="padding"?"paddingRight":"marginRight"];return[It(n),It(o),It(r)]},Ml=function(e){if(e===void 0&&(e="margin"),typeof window>"u")return bl;var t=wl(e),n=document.documentElement.clientWidth,o=window.innerWidth;return{left:t[0],top:t[1],right:t[2],gap:Math.max(0,o-n+t[2]-t[0])}},_l=lo(),qe="data-scroll-locked",Cl=function(e,t,n,o){var r=e.left,a=e.top,i=e.right,c=e.gap;return n===void 0&&(n="margin"),`
  .`.concat(sl,` {
   overflow: hidden `).concat(o,`;
   padding-right: `).concat(c,"px ").concat(o,`;
  }
  body[`).concat(qe,`] {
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
  
  body[`).concat(qe,`] {
    `).concat(il,": ").concat(c,`px;
  }
`)},$n=function(){var e=parseInt(document.body.getAttribute(qe)||"0",10);return isFinite(e)?e:0},El=function(){d.useEffect(function(){return document.body.setAttribute(qe,($n()+1).toString()),function(){var e=$n()-1;e<=0?document.body.removeAttribute(qe):document.body.setAttribute(qe,e.toString())}},[])},Nl=function(e){var t=e.noRelative,n=e.noImportant,o=e.gapMode,r=o===void 0?"margin":o;El();var a=d.useMemo(function(){return Ml(r)},[r]);return d.createElement(_l,{styles:Cl(a,!t,r,n?"":"!important")})},Ut=!1;if(typeof window<"u")try{var lt=Object.defineProperty({},"passive",{get:function(){return Ut=!0,!0}});window.addEventListener("test",lt,lt),window.removeEventListener("test",lt,lt)}catch{Ut=!1}var Fe=Ut?{passive:!1}:!1,Sl=function(e){return e.tagName==="TEXTAREA"},uo=function(e,t){if(!(e instanceof Element))return!1;var n=window.getComputedStyle(e);return n[t]!=="hidden"&&!(n.overflowY===n.overflowX&&!Sl(e)&&n[t]==="visible")},Al=function(e){return uo(e,"overflowY")},Rl=function(e){return uo(e,"overflowX")},On=function(e,t){var n=t.ownerDocument,o=t;do{typeof ShadowRoot<"u"&&o instanceof ShadowRoot&&(o=o.host);var r=fo(e,o);if(r){var a=ho(e,o),i=a[1],c=a[2];if(i>c)return!0}o=o.parentNode}while(o&&o!==n.body);return!1},Tl=function(e){var t=e.scrollTop,n=e.scrollHeight,o=e.clientHeight;return[t,n,o]},Pl=function(e){var t=e.scrollLeft,n=e.scrollWidth,o=e.clientWidth;return[t,n,o]},fo=function(e,t){return e==="v"?Al(t):Rl(t)},ho=function(e,t){return e==="v"?Tl(t):Pl(t)},$l=function(e,t){return e==="h"&&t==="rtl"?-1:1},Ol=function(e,t,n,o,r){var a=$l(e,window.getComputedStyle(t).direction),i=a*o,c=n.target,u=t.contains(c),l=!1,h=i>0,s=0,p=0;do{if(!c)break;var y=ho(e,c),g=y[0],m=y[1],x=y[2],v=m-x-a*g;(g||v)&&fo(e,c)&&(s+=v,p+=g);var k=c.parentNode;c=k&&k.nodeType===Node.DOCUMENT_FRAGMENT_NODE?k.host:k}while(!u&&c!==document.body||u&&(t.contains(c)||t===c));return(h&&Math.abs(s)<1||!h&&Math.abs(p)<1)&&(l=!0),l},dt=function(e){return"changedTouches"in e?[e.changedTouches[0].clientX,e.changedTouches[0].clientY]:[0,0]},Dn=function(e){return[e.deltaX,e.deltaY]},Ln=function(e){return e&&"current"in e?e.current:e},Dl=function(e,t){return e[0]===t[0]&&e[1]===t[1]},Ll=function(e){return`
  .block-interactivity-`.concat(e,` {pointer-events: none;}
  .allow-interactivity-`).concat(e,` {pointer-events: all;}
`)},jl=0,Ve=[];function zl(e){var t=d.useRef([]),n=d.useRef([0,0]),o=d.useRef(),r=d.useState(jl++)[0],a=d.useState(lo)[0],i=d.useRef(e);d.useEffect(function(){i.current=e},[e]),d.useEffect(function(){if(e.inert){document.body.classList.add("block-interactivity-".concat(r));var m=al([e.lockRef.current],(e.shards||[]).map(Ln),!0).filter(Boolean);return m.forEach(function(x){return x.classList.add("allow-interactivity-".concat(r))}),function(){document.body.classList.remove("block-interactivity-".concat(r)),m.forEach(function(x){return x.classList.remove("allow-interactivity-".concat(r))})}}},[e.inert,e.lockRef.current,e.shards]);var c=d.useCallback(function(m,x){if("touches"in m&&m.touches.length===2||m.type==="wheel"&&m.ctrlKey)return!i.current.allowPinchZoom;var v=dt(m),k=n.current,M="deltaX"in m?m.deltaX:k[0]-v[0],w="deltaY"in m?m.deltaY:k[1]-v[1],C,N=m.target,E=Math.abs(M)>Math.abs(w)?"h":"v";if("touches"in m&&E==="h"&&N.type==="range")return!1;var $=window.getSelection(),z=$&&$.anchorNode,D=z?z===N||z.contains(N):!1;if(D)return!1;var I=On(E,N);if(!I)return!0;if(I?C=E:(C=E==="v"?"h":"v",I=On(E,N)),!I)return!1;if(!o.current&&"changedTouches"in m&&(M||w)&&(o.current=C),!C)return!0;var H=o.current||C;return Ol(H,x,m,H==="h"?M:w)},[]),u=d.useCallback(function(m){var x=m;if(!(!Ve.length||Ve[Ve.length-1]!==a)){var v="deltaY"in x?Dn(x):dt(x),k=t.current.filter(function(C){return C.name===x.type&&(C.target===x.target||x.target===C.shadowParent)&&Dl(C.delta,v)})[0];if(k&&k.should){x.cancelable&&x.preventDefault();return}if(!k){var M=(i.current.shards||[]).map(Ln).filter(Boolean).filter(function(C){return C.contains(x.target)}),w=M.length>0?c(x,M[0]):!i.current.noIsolation;w&&x.cancelable&&x.preventDefault()}}},[]),l=d.useCallback(function(m,x,v,k){var M={name:m,delta:x,target:v,should:k,shadowParent:Il(v)};t.current.push(M),setTimeout(function(){t.current=t.current.filter(function(w){return w!==M})},1)},[]),h=d.useCallback(function(m){n.current=dt(m),o.current=void 0},[]),s=d.useCallback(function(m){l(m.type,Dn(m),m.target,c(m,e.lockRef.current))},[]),p=d.useCallback(function(m){l(m.type,dt(m),m.target,c(m,e.lockRef.current))},[]);d.useEffect(function(){return Ve.push(a),e.setCallbacks({onScrollCapture:s,onWheelCapture:s,onTouchMoveCapture:p}),document.addEventListener("wheel",u,Fe),document.addEventListener("touchmove",u,Fe),document.addEventListener("touchstart",h,Fe),function(){Ve=Ve.filter(function(m){return m!==a}),document.removeEventListener("wheel",u,Fe),document.removeEventListener("touchmove",u,Fe),document.removeEventListener("touchstart",h,Fe)}},[]);var y=e.removeScrollBar,g=e.inert;return d.createElement(d.Fragment,null,g?d.createElement(a,{styles:Ll(r)}):null,y?d.createElement(Nl,{noRelative:e.noRelative,gapMode:e.gapMode}):null)}function Il(e){for(var t=null;e!==null;)e instanceof ShadowRoot&&(t=e.host,e=e.host),e=e.parentNode;return t}const Hl=pl(co,zl);var po=d.forwardRef(function(e,t){return d.createElement(Mt,he({},e,{ref:t,sideCar:Hl}))});po.classNames=Mt.classNames;var Fl=function(e){if(typeof document>"u")return null;var t=Array.isArray(e)?e[0]:e;return t.ownerDocument.body},Be=new WeakMap,ut=new WeakMap,ft={},Ht=0,yo=function(e){return e&&(e.host||yo(e.parentNode))},Vl=function(e,t){return t.map(function(n){if(e.contains(n))return n;var o=yo(n);return o&&e.contains(o)?o:(console.error("aria-hidden",n,"in not contained inside",e,". Doing nothing"),null)}).filter(function(n){return!!n})},Bl=function(e,t,n,o){var r=Vl(t,Array.isArray(e)?e:[e]);ft[n]||(ft[n]=new WeakMap);var a=ft[n],i=[],c=new Set,u=new Set(r),l=function(s){!s||c.has(s)||(c.add(s),l(s.parentNode))};r.forEach(l);var h=function(s){!s||u.has(s)||Array.prototype.forEach.call(s.children,function(p){if(c.has(p))h(p);else try{var y=p.getAttribute(o),g=y!==null&&y!=="false",m=(Be.get(p)||0)+1,x=(a.get(p)||0)+1;Be.set(p,m),a.set(p,x),i.push(p),m===1&&g&&ut.set(p,!0),x===1&&p.setAttribute(n,"true"),g||p.setAttribute(o,"true")}catch(v){console.error("aria-hidden: cannot operate on ",p,v)}})};return h(t),c.clear(),Ht++,function(){i.forEach(function(s){var p=Be.get(s)-1,y=a.get(s)-1;Be.set(s,p),a.set(s,y),p||(ut.has(s)||s.removeAttribute(o),ut.delete(s)),y||s.removeAttribute(n)}),Ht--,Ht||(Be=new WeakMap,Be=new WeakMap,ut=new WeakMap,ft={})}},ql=function(e,t,n){n===void 0&&(n="data-aria-hidden");var o=Array.from(Array.isArray(e)?e:[e]),r=Fl(e);return r?(o.push.apply(o,Array.from(r.querySelectorAll("[aria-live], script"))),Bl(o,r,n,"aria-hidden")):function(){return null}},_t="Dialog",[mo]=Qt(_t),[Wl,ue]=mo(_t),vo=e=>{const{__scopeDialog:t,children:n,open:o,defaultOpen:r,onOpenChange:a,modal:i=!0}=e,c=d.useRef(null),u=d.useRef(null),[l,h]=Jn({prop:o,defaultProp:r??!1,onChange:a,caller:_t});return _.jsx(Wl,{scope:t,triggerRef:c,contentRef:u,contentId:pt(),titleId:pt(),descriptionId:pt(),open:l,onOpenChange:h,onOpenToggle:d.useCallback(()=>h(s=>!s),[h]),modal:i,children:n})};vo.displayName=_t;var go="DialogTrigger",Ul=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(go,n),a=de(t,r.triggerRef);return _.jsx(J.button,{type:"button","aria-haspopup":"dialog","aria-expanded":r.open,"aria-controls":r.contentId,"data-state":on(r.open),...o,ref:a,onClick:Q(e.onClick,r.onOpenToggle)})});Ul.displayName=go;var tn="DialogPortal",[Yl,xo]=mo(tn,{forceMount:void 0}),ko=e=>{const{__scopeDialog:t,forceMount:n,children:o,container:r}=e,a=ue(tn,t);return _.jsx(Yl,{scope:t,forceMount:n,children:d.Children.map(o,i=>_.jsx(Ze,{present:n||a.open,children:_.jsx(en,{asChild:!0,container:r,children:i})}))})};ko.displayName=tn;var gt="DialogOverlay",bo=d.forwardRef((e,t)=>{const n=xo(gt,e.__scopeDialog),{forceMount:o=n.forceMount,...r}=e,a=ue(gt,e.__scopeDialog);return a.modal?_.jsx(Ze,{present:o||a.open,children:_.jsx(Zl,{...r,ref:t})}):null});bo.displayName=gt;var Xl=eo("DialogOverlay.RemoveScroll"),Zl=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(gt,n);return _.jsx(po,{as:Xl,allowPinchZoom:!0,shards:[r.contentRef],children:_.jsx(J.div,{"data-state":on(r.open),...o,ref:t,style:{pointerEvents:"auto",...o.style}})})}),Oe="DialogContent",wo=d.forwardRef((e,t)=>{const n=xo(Oe,e.__scopeDialog),{forceMount:o=n.forceMount,...r}=e,a=ue(Oe,e.__scopeDialog);return _.jsx(Ze,{present:o||a.open,children:a.modal?_.jsx(Gl,{...r,ref:t}):_.jsx(Kl,{...r,ref:t})})});wo.displayName=Oe;var Gl=d.forwardRef((e,t)=>{const n=ue(Oe,e.__scopeDialog),o=d.useRef(null),r=de(t,n.contentRef,o);return d.useEffect(()=>{const a=o.current;if(a)return ql(a)},[]),_.jsx(Mo,{...e,ref:r,trapFocus:n.open,disableOutsidePointerEvents:!0,onCloseAutoFocus:Q(e.onCloseAutoFocus,a=>{var i;a.preventDefault(),(i=n.triggerRef.current)==null||i.focus()}),onPointerDownOutside:Q(e.onPointerDownOutside,a=>{const i=a.detail.originalEvent,c=i.button===0&&i.ctrlKey===!0;(i.button===2||c)&&a.preventDefault()}),onFocusOutside:Q(e.onFocusOutside,a=>a.preventDefault())})}),Kl=d.forwardRef((e,t)=>{const n=ue(Oe,e.__scopeDialog),o=d.useRef(!1),r=d.useRef(!1);return _.jsx(Mo,{...e,ref:t,trapFocus:!1,disableOutsidePointerEvents:!1,onCloseAutoFocus:a=>{var i,c;(i=e.onCloseAutoFocus)==null||i.call(e,a),a.defaultPrevented||(o.current||(c=n.triggerRef.current)==null||c.focus(),a.preventDefault()),o.current=!1,r.current=!1},onInteractOutside:a=>{var u,l;(u=e.onInteractOutside)==null||u.call(e,a),a.defaultPrevented||(o.current=!0,a.detail.originalEvent.type==="pointerdown"&&(r.current=!0));const i=a.target;((l=n.triggerRef.current)==null?void 0:l.contains(i))&&a.preventDefault(),a.detail.originalEvent.type==="focusin"&&r.current&&a.preventDefault()}})}),Mo=d.forwardRef((e,t)=>{const{__scopeDialog:n,trapFocus:o,onOpenAutoFocus:r,onCloseAutoFocus:a,...i}=e,c=ue(Oe,n),u=d.useRef(null),l=de(t,u);return rl(),_.jsxs(_.Fragment,{children:[_.jsx(ro,{asChild:!0,loop:!0,trapped:o,onMountAutoFocus:r,onUnmountAutoFocus:a,children:_.jsx(Jt,{role:"dialog",id:c.contentId,"aria-describedby":c.descriptionId,"aria-labelledby":c.titleId,"data-state":on(c.open),...i,ref:l,onDismiss:()=>c.onOpenChange(!1)})}),_.jsxs(_.Fragment,{children:[_.jsx(Ql,{titleId:c.titleId}),_.jsx(ed,{contentRef:u,descriptionId:c.descriptionId})]})]})}),nn="DialogTitle",_o=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(nn,n);return _.jsx(J.h2,{id:r.titleId,...o,ref:t})});_o.displayName=nn;var Co="DialogDescription",Eo=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(Co,n);return _.jsx(J.p,{id:r.descriptionId,...o,ref:t})});Eo.displayName=Co;var No="DialogClose",So=d.forwardRef((e,t)=>{const{__scopeDialog:n,...o}=e,r=ue(No,n);return _.jsx(J.button,{type:"button",...o,ref:t,onClick:Q(e.onClick,()=>r.onOpenChange(!1))})});So.displayName=No;function on(e){return e?"open":"closed"}var Ao="DialogTitleWarning",[kf,Ro]=Cc(Ao,{contentName:Oe,titleName:nn,docsSlug:"dialog"}),Ql=({titleId:e})=>{const t=Ro(Ao),n=`\`${t.contentName}\` requires a \`${t.titleName}\` for the component to be accessible for screen reader users.

If you want to hide the \`${t.titleName}\`, you can wrap it with our VisuallyHidden component.

For more information, see https://radix-ui.com/primitives/docs/components/${t.docsSlug}`;return d.useEffect(()=>{e&&(document.getElementById(e)||console.error(n))},[n,e]),null},Jl="DialogDescriptionWarning",ed=({contentRef:e,descriptionId:t})=>{const o=`Warning: Missing \`Description\` or \`aria-describedby={undefined}\` for {${Ro(Jl).contentName}}.`;return d.useEffect(()=>{var a;const r=(a=e.current)==null?void 0:a.getAttribute("aria-describedby");t&&r&&(document.getElementById(t)||console.warn(o))},[o,e,t]),null},bf=vo,wf=ko,Mf=bo,_f=wo,Cf=_o,Ef=Eo,Nf=So;const td=["top","right","bottom","left"],Ee=Math.min,ne=Math.max,xt=Math.round,ht=Math.floor,ye=e=>({x:e,y:e}),nd={left:"right",right:"left",bottom:"top",top:"bottom"};function Yt(e,t,n){return ne(e,Ee(t,n))}function ke(e,t){return typeof e=="function"?e(t):e}function be(e){return e.split("-")[0]}function Ge(e){return e.split("-")[1]}function rn(e){return e==="x"?"y":"x"}function an(e){return e==="y"?"height":"width"}function pe(e){const t=e[0];return t==="t"||t==="b"?"y":"x"}function sn(e){return rn(pe(e))}function od(e,t,n){n===void 0&&(n=!1);const o=Ge(e),r=sn(e),a=an(r);let i=r==="x"?o===(n?"end":"start")?"right":"left":o==="start"?"bottom":"top";return t.reference[a]>t.floating[a]&&(i=kt(i)),[i,kt(i)]}function rd(e){const t=kt(e);return[Xt(e),t,Xt(t)]}function Xt(e){return e.includes("start")?e.replace("start","end"):e.replace("end","start")}const jn=["left","right"],zn=["right","left"],ad=["top","bottom"],sd=["bottom","top"];function id(e,t,n){switch(e){case"top":case"bottom":return n?t?zn:jn:t?jn:zn;case"left":case"right":return t?ad:sd;default:return[]}}function cd(e,t,n,o){const r=Ge(e);let a=id(be(e),n==="start",o);return r&&(a=a.map(i=>i+"-"+r),t&&(a=a.concat(a.map(Xt)))),a}function kt(e){const t=be(e);return nd[t]+e.slice(t.length)}function ld(e){return{top:0,right:0,bottom:0,left:0,...e}}function To(e){return typeof e!="number"?ld(e):{top:e,right:e,bottom:e,left:e}}function bt(e){const{x:t,y:n,width:o,height:r}=e;return{width:o,height:r,top:n,left:t,right:t+o,bottom:n+r,x:t,y:n}}function In(e,t,n){let{reference:o,floating:r}=e;const a=pe(t),i=sn(t),c=an(i),u=be(t),l=a==="y",h=o.x+o.width/2-r.width/2,s=o.y+o.height/2-r.height/2,p=o[c]/2-r[c]/2;let y;switch(u){case"top":y={x:h,y:o.y-r.height};break;case"bottom":y={x:h,y:o.y+o.height};break;case"right":y={x:o.x+o.width,y:s};break;case"left":y={x:o.x-r.width,y:s};break;default:y={x:o.x,y:o.y}}switch(Ge(t)){case"start":y[i]-=p*(n&&l?-1:1);break;case"end":y[i]+=p*(n&&l?-1:1);break}return y}async function dd(e,t){var n;t===void 0&&(t={});const{x:o,y:r,platform:a,rects:i,elements:c,strategy:u}=e,{boundary:l="clippingAncestors",rootBoundary:h="viewport",elementContext:s="floating",altBoundary:p=!1,padding:y=0}=ke(t,e),g=To(y),x=c[p?s==="floating"?"reference":"floating":s],v=bt(await a.getClippingRect({element:(n=await(a.isElement==null?void 0:a.isElement(x)))==null||n?x:x.contextElement||await(a.getDocumentElement==null?void 0:a.getDocumentElement(c.floating)),boundary:l,rootBoundary:h,strategy:u})),k=s==="floating"?{x:o,y:r,width:i.floating.width,height:i.floating.height}:i.reference,M=await(a.getOffsetParent==null?void 0:a.getOffsetParent(c.floating)),w=await(a.isElement==null?void 0:a.isElement(M))?await(a.getScale==null?void 0:a.getScale(M))||{x:1,y:1}:{x:1,y:1},C=bt(a.convertOffsetParentRelativeRectToViewportRelativeRect?await a.convertOffsetParentRelativeRectToViewportRelativeRect({elements:c,rect:k,offsetParent:M,strategy:u}):k);return{top:(v.top-C.top+g.top)/w.y,bottom:(C.bottom-v.bottom+g.bottom)/w.y,left:(v.left-C.left+g.left)/w.x,right:(C.right-v.right+g.right)/w.x}}const ud=50,fd=async(e,t,n)=>{const{placement:o="bottom",strategy:r="absolute",middleware:a=[],platform:i}=n,c=i.detectOverflow?i:{...i,detectOverflow:dd},u=await(i.isRTL==null?void 0:i.isRTL(t));let l=await i.getElementRects({reference:e,floating:t,strategy:r}),{x:h,y:s}=In(l,o,u),p=o,y=0;const g={};for(let m=0;m<a.length;m++){const x=a[m];if(!x)continue;const{name:v,fn:k}=x,{x:M,y:w,data:C,reset:N}=await k({x:h,y:s,initialPlacement:o,placement:p,strategy:r,middlewareData:g,rects:l,platform:c,elements:{reference:e,floating:t}});h=M??h,s=w??s,g[v]={...g[v],...C},N&&y<ud&&(y++,typeof N=="object"&&(N.placement&&(p=N.placement),N.rects&&(l=N.rects===!0?await i.getElementRects({reference:e,floating:t,strategy:r}):N.rects),{x:h,y:s}=In(l,p,u)),m=-1)}return{x:h,y:s,placement:p,strategy:r,middlewareData:g}},hd=e=>({name:"arrow",options:e,async fn(t){const{x:n,y:o,placement:r,rects:a,platform:i,elements:c,middlewareData:u}=t,{element:l,padding:h=0}=ke(e,t)||{};if(l==null)return{};const s=To(h),p={x:n,y:o},y=sn(r),g=an(y),m=await i.getDimensions(l),x=y==="y",v=x?"top":"left",k=x?"bottom":"right",M=x?"clientHeight":"clientWidth",w=a.reference[g]+a.reference[y]-p[y]-a.floating[g],C=p[y]-a.reference[y],N=await(i.getOffsetParent==null?void 0:i.getOffsetParent(l));let E=N?N[M]:0;(!E||!await(i.isElement==null?void 0:i.isElement(N)))&&(E=c.floating[M]||a.floating[g]);const $=w/2-C/2,z=E/2-m[g]/2-1,D=Ee(s[v],z),I=Ee(s[k],z),H=D,O=E-m[g]-I,j=E/2-m[g]/2+$,W=Yt(H,j,O),S=!u.arrow&&Ge(r)!=null&&j!==W&&a.reference[g]/2-(j<H?D:I)-m[g]/2<0,T=S?j<H?j-H:j-O:0;return{[y]:p[y]+T,data:{[y]:W,centerOffset:j-W-T,...S&&{alignmentOffset:T}},reset:S}}}),pd=function(e){return e===void 0&&(e={}),{name:"flip",options:e,async fn(t){var n,o;const{placement:r,middlewareData:a,rects:i,initialPlacement:c,platform:u,elements:l}=t,{mainAxis:h=!0,crossAxis:s=!0,fallbackPlacements:p,fallbackStrategy:y="bestFit",fallbackAxisSideDirection:g="none",flipAlignment:m=!0,...x}=ke(e,t);if((n=a.arrow)!=null&&n.alignmentOffset)return{};const v=be(r),k=pe(c),M=be(c)===c,w=await(u.isRTL==null?void 0:u.isRTL(l.floating)),C=p||(M||!m?[kt(c)]:rd(c)),N=g!=="none";!p&&N&&C.push(...cd(c,m,g,w));const E=[c,...C],$=await u.detectOverflow(t,x),z=[];let D=((o=a.flip)==null?void 0:o.overflows)||[];if(h&&z.push($[v]),s){const j=od(r,i,w);z.push($[j[0]],$[j[1]])}if(D=[...D,{placement:r,overflows:z}],!z.every(j=>j<=0)){var I,H;const j=(((I=a.flip)==null?void 0:I.index)||0)+1,W=E[j];if(W&&(!(s==="alignment"?k!==pe(W):!1)||D.every(A=>pe(A.placement)===k?A.overflows[0]>0:!0)))return{data:{index:j,overflows:D},reset:{placement:W}};let S=(H=D.filter(T=>T.overflows[0]<=0).sort((T,A)=>T.overflows[1]-A.overflows[1])[0])==null?void 0:H.placement;if(!S)switch(y){case"bestFit":{var O;const T=(O=D.filter(A=>{if(N){const F=pe(A.placement);return F===k||F==="y"}return!0}).map(A=>[A.placement,A.overflows.filter(F=>F>0).reduce((F,q)=>F+q,0)]).sort((A,F)=>A[1]-F[1])[0])==null?void 0:O[0];T&&(S=T);break}case"initialPlacement":S=c;break}if(r!==S)return{reset:{placement:S}}}return{}}}};function Hn(e,t){return{top:e.top-t.height,right:e.right-t.width,bottom:e.bottom-t.height,left:e.left-t.width}}function Fn(e){return td.some(t=>e[t]>=0)}const yd=function(e){return e===void 0&&(e={}),{name:"hide",options:e,async fn(t){const{rects:n,platform:o}=t,{strategy:r="referenceHidden",...a}=ke(e,t);switch(r){case"referenceHidden":{const i=await o.detectOverflow(t,{...a,elementContext:"reference"}),c=Hn(i,n.reference);return{data:{referenceHiddenOffsets:c,referenceHidden:Fn(c)}}}case"escaped":{const i=await o.detectOverflow(t,{...a,altBoundary:!0}),c=Hn(i,n.floating);return{data:{escapedOffsets:c,escaped:Fn(c)}}}default:return{}}}}},Po=new Set(["left","top"]);async function md(e,t){const{placement:n,platform:o,elements:r}=e,a=await(o.isRTL==null?void 0:o.isRTL(r.floating)),i=be(n),c=Ge(n),u=pe(n)==="y",l=Po.has(i)?-1:1,h=a&&u?-1:1,s=ke(t,e);let{mainAxis:p,crossAxis:y,alignmentAxis:g}=typeof s=="number"?{mainAxis:s,crossAxis:0,alignmentAxis:null}:{mainAxis:s.mainAxis||0,crossAxis:s.crossAxis||0,alignmentAxis:s.alignmentAxis};return c&&typeof g=="number"&&(y=c==="end"?g*-1:g),u?{x:y*h,y:p*l}:{x:p*l,y:y*h}}const vd=function(e){return e===void 0&&(e=0),{name:"offset",options:e,async fn(t){var n,o;const{x:r,y:a,placement:i,middlewareData:c}=t,u=await md(t,e);return i===((n=c.offset)==null?void 0:n.placement)&&(o=c.arrow)!=null&&o.alignmentOffset?{}:{x:r+u.x,y:a+u.y,data:{...u,placement:i}}}}},gd=function(e){return e===void 0&&(e={}),{name:"shift",options:e,async fn(t){const{x:n,y:o,placement:r,platform:a}=t,{mainAxis:i=!0,crossAxis:c=!1,limiter:u={fn:v=>{let{x:k,y:M}=v;return{x:k,y:M}}},...l}=ke(e,t),h={x:n,y:o},s=await a.detectOverflow(t,l),p=pe(be(r)),y=rn(p);let g=h[y],m=h[p];if(i){const v=y==="y"?"top":"left",k=y==="y"?"bottom":"right",M=g+s[v],w=g-s[k];g=Yt(M,g,w)}if(c){const v=p==="y"?"top":"left",k=p==="y"?"bottom":"right",M=m+s[v],w=m-s[k];m=Yt(M,m,w)}const x=u.fn({...t,[y]:g,[p]:m});return{...x,data:{x:x.x-n,y:x.y-o,enabled:{[y]:i,[p]:c}}}}}},xd=function(e){return e===void 0&&(e={}),{options:e,fn(t){const{x:n,y:o,placement:r,rects:a,middlewareData:i}=t,{offset:c=0,mainAxis:u=!0,crossAxis:l=!0}=ke(e,t),h={x:n,y:o},s=pe(r),p=rn(s);let y=h[p],g=h[s];const m=ke(c,t),x=typeof m=="number"?{mainAxis:m,crossAxis:0}:{mainAxis:0,crossAxis:0,...m};if(u){const M=p==="y"?"height":"width",w=a.reference[p]-a.floating[M]+x.mainAxis,C=a.reference[p]+a.reference[M]-x.mainAxis;y<w?y=w:y>C&&(y=C)}if(l){var v,k;const M=p==="y"?"width":"height",w=Po.has(be(r)),C=a.reference[s]-a.floating[M]+(w&&((v=i.offset)==null?void 0:v[s])||0)+(w?0:x.crossAxis),N=a.reference[s]+a.reference[M]+(w?0:((k=i.offset)==null?void 0:k[s])||0)-(w?x.crossAxis:0);g<C?g=C:g>N&&(g=N)}return{[p]:y,[s]:g}}}},kd=function(e){return e===void 0&&(e={}),{name:"size",options:e,async fn(t){var n,o;const{placement:r,rects:a,platform:i,elements:c}=t,{apply:u=()=>{},...l}=ke(e,t),h=await i.detectOverflow(t,l),s=be(r),p=Ge(r),y=pe(r)==="y",{width:g,height:m}=a.floating;let x,v;s==="top"||s==="bottom"?(x=s,v=p===(await(i.isRTL==null?void 0:i.isRTL(c.floating))?"start":"end")?"left":"right"):(v=s,x=p==="end"?"top":"bottom");const k=m-h.top-h.bottom,M=g-h.left-h.right,w=Ee(m-h[x],k),C=Ee(g-h[v],M),N=!t.middlewareData.shift;let E=w,$=C;if((n=t.middlewareData.shift)!=null&&n.enabled.x&&($=M),(o=t.middlewareData.shift)!=null&&o.enabled.y&&(E=k),N&&!p){const D=ne(h.left,0),I=ne(h.right,0),H=ne(h.top,0),O=ne(h.bottom,0);y?$=g-2*(D!==0||I!==0?D+I:ne(h.left,h.right)):E=m-2*(H!==0||O!==0?H+O:ne(h.top,h.bottom))}await u({...t,availableWidth:$,availableHeight:E});const z=await i.getDimensions(c.floating);return g!==z.width||m!==z.height?{reset:{rects:!0}}:{}}}};function Ct(){return typeof window<"u"}function Ke(e){return $o(e)?(e.nodeName||"").toLowerCase():"#document"}function oe(e){var t;return(e==null||(t=e.ownerDocument)==null?void 0:t.defaultView)||window}function me(e){var t;return(t=($o(e)?e.ownerDocument:e.document)||window.document)==null?void 0:t.documentElement}function $o(e){return Ct()?e instanceof Node||e instanceof oe(e).Node:!1}function ce(e){return Ct()?e instanceof Element||e instanceof oe(e).Element:!1}function we(e){return Ct()?e instanceof HTMLElement||e instanceof oe(e).HTMLElement:!1}function Vn(e){return!Ct()||typeof ShadowRoot>"u"?!1:e instanceof ShadowRoot||e instanceof oe(e).ShadowRoot}function et(e){const{overflow:t,overflowX:n,overflowY:o,display:r}=le(e);return/auto|scroll|overlay|hidden|clip/.test(t+o+n)&&r!=="inline"&&r!=="contents"}function bd(e){return/^(table|td|th)$/.test(Ke(e))}function Et(e){try{if(e.matches(":popover-open"))return!0}catch{}try{return e.matches(":modal")}catch{return!1}}const wd=/transform|translate|scale|rotate|perspective|filter/,Md=/paint|layout|strict|content/,$e=e=>!!e&&e!=="none";let Ft;function cn(e){const t=ce(e)?le(e):e;return $e(t.transform)||$e(t.translate)||$e(t.scale)||$e(t.rotate)||$e(t.perspective)||!ln()&&($e(t.backdropFilter)||$e(t.filter))||wd.test(t.willChange||"")||Md.test(t.contain||"")}function _d(e){let t=Ne(e);for(;we(t)&&!Ye(t);){if(cn(t))return t;if(Et(t))return null;t=Ne(t)}return null}function ln(){return Ft==null&&(Ft=typeof CSS<"u"&&CSS.supports&&CSS.supports("-webkit-backdrop-filter","none")),Ft}function Ye(e){return/^(html|body|#document)$/.test(Ke(e))}function le(e){return oe(e).getComputedStyle(e)}function Nt(e){return ce(e)?{scrollLeft:e.scrollLeft,scrollTop:e.scrollTop}:{scrollLeft:e.scrollX,scrollTop:e.scrollY}}function Ne(e){if(Ke(e)==="html")return e;const t=e.assignedSlot||e.parentNode||Vn(e)&&e.host||me(e);return Vn(t)?t.host:t}function Oo(e){const t=Ne(e);return Ye(t)?e.ownerDocument?e.ownerDocument.body:e.body:we(t)&&et(t)?t:Oo(t)}function Qe(e,t,n){var o;t===void 0&&(t=[]),n===void 0&&(n=!0);const r=Oo(e),a=r===((o=e.ownerDocument)==null?void 0:o.body),i=oe(r);if(a){const c=Zt(i);return t.concat(i,i.visualViewport||[],et(r)?r:[],c&&n?Qe(c):[])}else return t.concat(r,Qe(r,[],n))}function Zt(e){return e.parent&&Object.getPrototypeOf(e.parent)?e.frameElement:null}function Do(e){const t=le(e);let n=parseFloat(t.width)||0,o=parseFloat(t.height)||0;const r=we(e),a=r?e.offsetWidth:n,i=r?e.offsetHeight:o,c=xt(n)!==a||xt(o)!==i;return c&&(n=a,o=i),{width:n,height:o,$:c}}function dn(e){return ce(e)?e:e.contextElement}function We(e){const t=dn(e);if(!we(t))return ye(1);const n=t.getBoundingClientRect(),{width:o,height:r,$:a}=Do(t);let i=(a?xt(n.width):n.width)/o,c=(a?xt(n.height):n.height)/r;return(!i||!Number.isFinite(i))&&(i=1),(!c||!Number.isFinite(c))&&(c=1),{x:i,y:c}}const Cd=ye(0);function Lo(e){const t=oe(e);return!ln()||!t.visualViewport?Cd:{x:t.visualViewport.offsetLeft,y:t.visualViewport.offsetTop}}function Ed(e,t,n){return t===void 0&&(t=!1),!n||t&&n!==oe(e)?!1:t}function De(e,t,n,o){t===void 0&&(t=!1),n===void 0&&(n=!1);const r=e.getBoundingClientRect(),a=dn(e);let i=ye(1);t&&(o?ce(o)&&(i=We(o)):i=We(e));const c=Ed(a,n,o)?Lo(a):ye(0);let u=(r.left+c.x)/i.x,l=(r.top+c.y)/i.y,h=r.width/i.x,s=r.height/i.y;if(a){const p=oe(a),y=o&&ce(o)?oe(o):o;let g=p,m=Zt(g);for(;m&&o&&y!==g;){const x=We(m),v=m.getBoundingClientRect(),k=le(m),M=v.left+(m.clientLeft+parseFloat(k.paddingLeft))*x.x,w=v.top+(m.clientTop+parseFloat(k.paddingTop))*x.y;u*=x.x,l*=x.y,h*=x.x,s*=x.y,u+=M,l+=w,g=oe(m),m=Zt(g)}}return bt({width:h,height:s,x:u,y:l})}function St(e,t){const n=Nt(e).scrollLeft;return t?t.left+n:De(me(e)).left+n}function jo(e,t){const n=e.getBoundingClientRect(),o=n.left+t.scrollLeft-St(e,n),r=n.top+t.scrollTop;return{x:o,y:r}}function Nd(e){let{elements:t,rect:n,offsetParent:o,strategy:r}=e;const a=r==="fixed",i=me(o),c=t?Et(t.floating):!1;if(o===i||c&&a)return n;let u={scrollLeft:0,scrollTop:0},l=ye(1);const h=ye(0),s=we(o);if((s||!s&&!a)&&((Ke(o)!=="body"||et(i))&&(u=Nt(o)),s)){const y=De(o);l=We(o),h.x=y.x+o.clientLeft,h.y=y.y+o.clientTop}const p=i&&!s&&!a?jo(i,u):ye(0);return{width:n.width*l.x,height:n.height*l.y,x:n.x*l.x-u.scrollLeft*l.x+h.x+p.x,y:n.y*l.y-u.scrollTop*l.y+h.y+p.y}}function Sd(e){return Array.from(e.getClientRects())}function Ad(e){const t=me(e),n=Nt(e),o=e.ownerDocument.body,r=ne(t.scrollWidth,t.clientWidth,o.scrollWidth,o.clientWidth),a=ne(t.scrollHeight,t.clientHeight,o.scrollHeight,o.clientHeight);let i=-n.scrollLeft+St(e);const c=-n.scrollTop;return le(o).direction==="rtl"&&(i+=ne(t.clientWidth,o.clientWidth)-r),{width:r,height:a,x:i,y:c}}const Bn=25;function Rd(e,t){const n=oe(e),o=me(e),r=n.visualViewport;let a=o.clientWidth,i=o.clientHeight,c=0,u=0;if(r){a=r.width,i=r.height;const h=ln();(!h||h&&t==="fixed")&&(c=r.offsetLeft,u=r.offsetTop)}const l=St(o);if(l<=0){const h=o.ownerDocument,s=h.body,p=getComputedStyle(s),y=h.compatMode==="CSS1Compat"&&parseFloat(p.marginLeft)+parseFloat(p.marginRight)||0,g=Math.abs(o.clientWidth-s.clientWidth-y);g<=Bn&&(a-=g)}else l<=Bn&&(a+=l);return{width:a,height:i,x:c,y:u}}function Td(e,t){const n=De(e,!0,t==="fixed"),o=n.top+e.clientTop,r=n.left+e.clientLeft,a=we(e)?We(e):ye(1),i=e.clientWidth*a.x,c=e.clientHeight*a.y,u=r*a.x,l=o*a.y;return{width:i,height:c,x:u,y:l}}function qn(e,t,n){let o;if(t==="viewport")o=Rd(e,n);else if(t==="document")o=Ad(me(e));else if(ce(t))o=Td(t,n);else{const r=Lo(e);o={x:t.x-r.x,y:t.y-r.y,width:t.width,height:t.height}}return bt(o)}function zo(e,t){const n=Ne(e);return n===t||!ce(n)||Ye(n)?!1:le(n).position==="fixed"||zo(n,t)}function Pd(e,t){const n=t.get(e);if(n)return n;let o=Qe(e,[],!1).filter(c=>ce(c)&&Ke(c)!=="body"),r=null;const a=le(e).position==="fixed";let i=a?Ne(e):e;for(;ce(i)&&!Ye(i);){const c=le(i),u=cn(i);!u&&c.position==="fixed"&&(r=null),(a?!u&&!r:!u&&c.position==="static"&&!!r&&(r.position==="absolute"||r.position==="fixed")||et(i)&&!u&&zo(e,i))?o=o.filter(h=>h!==i):r=c,i=Ne(i)}return t.set(e,o),o}function $d(e){let{element:t,boundary:n,rootBoundary:o,strategy:r}=e;const i=[...n==="clippingAncestors"?Et(t)?[]:Pd(t,this._c):[].concat(n),o],c=qn(t,i[0],r);let u=c.top,l=c.right,h=c.bottom,s=c.left;for(let p=1;p<i.length;p++){const y=qn(t,i[p],r);u=ne(y.top,u),l=Ee(y.right,l),h=Ee(y.bottom,h),s=ne(y.left,s)}return{width:l-s,height:h-u,x:s,y:u}}function Od(e){const{width:t,height:n}=Do(e);return{width:t,height:n}}function Dd(e,t,n){const o=we(t),r=me(t),a=n==="fixed",i=De(e,!0,a,t);let c={scrollLeft:0,scrollTop:0};const u=ye(0);function l(){u.x=St(r)}if(o||!o&&!a)if((Ke(t)!=="body"||et(r))&&(c=Nt(t)),o){const y=De(t,!0,a,t);u.x=y.x+t.clientLeft,u.y=y.y+t.clientTop}else r&&l();a&&!o&&r&&l();const h=r&&!o&&!a?jo(r,c):ye(0),s=i.left+c.scrollLeft-u.x-h.x,p=i.top+c.scrollTop-u.y-h.y;return{x:s,y:p,width:i.width,height:i.height}}function Vt(e){return le(e).position==="static"}function Wn(e,t){if(!we(e)||le(e).position==="fixed")return null;if(t)return t(e);let n=e.offsetParent;return me(e)===n&&(n=n.ownerDocument.body),n}function Io(e,t){const n=oe(e);if(Et(e))return n;if(!we(e)){let r=Ne(e);for(;r&&!Ye(r);){if(ce(r)&&!Vt(r))return r;r=Ne(r)}return n}let o=Wn(e,t);for(;o&&bd(o)&&Vt(o);)o=Wn(o,t);return o&&Ye(o)&&Vt(o)&&!cn(o)?n:o||_d(e)||n}const Ld=async function(e){const t=this.getOffsetParent||Io,n=this.getDimensions,o=await n(e.floating);return{reference:Dd(e.reference,await t(e.floating),e.strategy),floating:{x:0,y:0,width:o.width,height:o.height}}};function jd(e){return le(e).direction==="rtl"}const zd={convertOffsetParentRelativeRectToViewportRelativeRect:Nd,getDocumentElement:me,getClippingRect:$d,getOffsetParent:Io,getElementRects:Ld,getClientRects:Sd,getDimensions:Od,getScale:We,isElement:ce,isRTL:jd};function Ho(e,t){return e.x===t.x&&e.y===t.y&&e.width===t.width&&e.height===t.height}function Id(e,t){let n=null,o;const r=me(e);function a(){var c;clearTimeout(o),(c=n)==null||c.disconnect(),n=null}function i(c,u){c===void 0&&(c=!1),u===void 0&&(u=1),a();const l=e.getBoundingClientRect(),{left:h,top:s,width:p,height:y}=l;if(c||t(),!p||!y)return;const g=ht(s),m=ht(r.clientWidth-(h+p)),x=ht(r.clientHeight-(s+y)),v=ht(h),M={rootMargin:-g+"px "+-m+"px "+-x+"px "+-v+"px",threshold:ne(0,Ee(1,u))||1};let w=!0;function C(N){const E=N[0].intersectionRatio;if(E!==u){if(!w)return i();E?i(!1,E):o=setTimeout(()=>{i(!1,1e-7)},1e3)}E===1&&!Ho(l,e.getBoundingClientRect())&&i(),w=!1}try{n=new IntersectionObserver(C,{...M,root:r.ownerDocument})}catch{n=new IntersectionObserver(C,M)}n.observe(e)}return i(!0),a}function Hd(e,t,n,o){o===void 0&&(o={});const{ancestorScroll:r=!0,ancestorResize:a=!0,elementResize:i=typeof ResizeObserver=="function",layoutShift:c=typeof IntersectionObserver=="function",animationFrame:u=!1}=o,l=dn(e),h=r||a?[...l?Qe(l):[],...t?Qe(t):[]]:[];h.forEach(v=>{r&&v.addEventListener("scroll",n,{passive:!0}),a&&v.addEventListener("resize",n)});const s=l&&c?Id(l,n):null;let p=-1,y=null;i&&(y=new ResizeObserver(v=>{let[k]=v;k&&k.target===l&&y&&t&&(y.unobserve(t),cancelAnimationFrame(p),p=requestAnimationFrame(()=>{var M;(M=y)==null||M.observe(t)})),n()}),l&&!u&&y.observe(l),t&&y.observe(t));let g,m=u?De(e):null;u&&x();function x(){const v=De(e);m&&!Ho(m,v)&&n(),m=v,g=requestAnimationFrame(x)}return n(),()=>{var v;h.forEach(k=>{r&&k.removeEventListener("scroll",n),a&&k.removeEventListener("resize",n)}),s==null||s(),(v=y)==null||v.disconnect(),y=null,u&&cancelAnimationFrame(g)}}const Fd=vd,Vd=gd,Bd=pd,qd=kd,Wd=yd,Un=hd,Ud=xd,Yd=(e,t,n)=>{const o=new Map,r={platform:zd,...n},a={...r.platform,_c:o};return fd(e,t,{...r,platform:a})};var Xd=typeof document<"u",Zd=function(){},vt=Xd?d.useLayoutEffect:Zd;function wt(e,t){if(e===t)return!0;if(typeof e!=typeof t)return!1;if(typeof e=="function"&&e.toString()===t.toString())return!0;let n,o,r;if(e&&t&&typeof e=="object"){if(Array.isArray(e)){if(n=e.length,n!==t.length)return!1;for(o=n;o--!==0;)if(!wt(e[o],t[o]))return!1;return!0}if(r=Object.keys(e),n=r.length,n!==Object.keys(t).length)return!1;for(o=n;o--!==0;)if(!{}.hasOwnProperty.call(t,r[o]))return!1;for(o=n;o--!==0;){const a=r[o];if(!(a==="_owner"&&e.$$typeof)&&!wt(e[a],t[a]))return!1}return!0}return e!==e&&t!==t}function Fo(e){return typeof window>"u"?1:(e.ownerDocument.defaultView||window).devicePixelRatio||1}function Yn(e,t){const n=Fo(e);return Math.round(t*n)/n}function Bt(e){const t=d.useRef(e);return vt(()=>{t.current=e}),t}function Gd(e){e===void 0&&(e={});const{placement:t="bottom",strategy:n="absolute",middleware:o=[],platform:r,elements:{reference:a,floating:i}={},transform:c=!0,whileElementsMounted:u,open:l}=e,[h,s]=d.useState({x:0,y:0,strategy:n,placement:t,middlewareData:{},isPositioned:!1}),[p,y]=d.useState(o);wt(p,o)||y(o);const[g,m]=d.useState(null),[x,v]=d.useState(null),k=d.useCallback(A=>{A!==N.current&&(N.current=A,m(A))},[]),M=d.useCallback(A=>{A!==E.current&&(E.current=A,v(A))},[]),w=a||g,C=i||x,N=d.useRef(null),E=d.useRef(null),$=d.useRef(h),z=u!=null,D=Bt(u),I=Bt(r),H=Bt(l),O=d.useCallback(()=>{if(!N.current||!E.current)return;const A={placement:t,strategy:n,middleware:p};I.current&&(A.platform=I.current),Yd(N.current,E.current,A).then(F=>{const q={...F,isPositioned:H.current!==!1};j.current&&!wt($.current,q)&&($.current=q,Gn.flushSync(()=>{s(q)}))})},[p,t,n,I,H]);vt(()=>{l===!1&&$.current.isPositioned&&($.current.isPositioned=!1,s(A=>({...A,isPositioned:!1})))},[l]);const j=d.useRef(!1);vt(()=>(j.current=!0,()=>{j.current=!1}),[]),vt(()=>{if(w&&(N.current=w),C&&(E.current=C),w&&C){if(D.current)return D.current(w,C,O);O()}},[w,C,O,D,z]);const W=d.useMemo(()=>({reference:N,floating:E,setReference:k,setFloating:M}),[k,M]),S=d.useMemo(()=>({reference:w,floating:C}),[w,C]),T=d.useMemo(()=>{const A={position:n,left:0,top:0};if(!S.floating)return A;const F=Yn(S.floating,h.x),q=Yn(S.floating,h.y);return c?{...A,transform:"translate("+F+"px, "+q+"px)",...Fo(S.floating)>=1.5&&{willChange:"transform"}}:{position:n,left:F,top:q}},[n,c,S.floating,h.x,h.y]);return d.useMemo(()=>({...h,update:O,refs:W,elements:S,floatingStyles:T}),[h,O,W,S,T])}const Kd=e=>{function t(n){return{}.hasOwnProperty.call(n,"current")}return{name:"arrow",options:e,fn(n){const{element:o,padding:r}=typeof e=="function"?e(n):e;return o&&t(o)?o.current!=null?Un({element:o.current,padding:r}).fn(n):{}:o?Un({element:o,padding:r}).fn(n):{}}}},Qd=(e,t)=>{const n=Fd(e);return{name:n.name,fn:n.fn,options:[e,t]}},Jd=(e,t)=>{const n=Vd(e);return{name:n.name,fn:n.fn,options:[e,t]}},e1=(e,t)=>({fn:Ud(e).fn,options:[e,t]}),t1=(e,t)=>{const n=Bd(e);return{name:n.name,fn:n.fn,options:[e,t]}},n1=(e,t)=>{const n=qd(e);return{name:n.name,fn:n.fn,options:[e,t]}},o1=(e,t)=>{const n=Wd(e);return{name:n.name,fn:n.fn,options:[e,t]}},r1=(e,t)=>{const n=Kd(e);return{name:n.name,fn:n.fn,options:[e,t]}};var a1="Arrow",Vo=d.forwardRef((e,t)=>{const{children:n,width:o=10,height:r=5,...a}=e;return _.jsx(J.svg,{...a,ref:t,width:o,height:r,viewBox:"0 0 30 10",preserveAspectRatio:"none",children:e.asChild?n:_.jsx("polygon",{points:"0,0 30,0 15,10"})})});Vo.displayName=a1;var s1=Vo;function i1(e){const[t,n]=d.useState(void 0);return Ce(()=>{if(e){n({width:e.offsetWidth,height:e.offsetHeight});const o=new ResizeObserver(r=>{if(!Array.isArray(r)||!r.length)return;const a=r[0];let i,c;if("borderBoxSize"in a){const u=a.borderBoxSize,l=Array.isArray(u)?u[0]:u;i=l.inlineSize,c=l.blockSize}else i=e.offsetWidth,c=e.offsetHeight;n({width:i,height:c})});return o.observe(e,{box:"border-box"}),()=>o.unobserve(e)}else n(void 0)},[e]),t}var un="Popper",[Bo,qo]=Qt(un),[c1,Wo]=Bo(un),Uo=e=>{const{__scopePopper:t,children:n}=e,[o,r]=d.useState(null);return _.jsx(c1,{scope:t,anchor:o,onAnchorChange:r,children:n})};Uo.displayName=un;var Yo="PopperAnchor",Xo=d.forwardRef((e,t)=>{const{__scopePopper:n,virtualRef:o,...r}=e,a=Wo(Yo,n),i=d.useRef(null),c=de(t,i),u=d.useRef(null);return d.useEffect(()=>{const l=u.current;u.current=(o==null?void 0:o.current)||i.current,l!==u.current&&a.onAnchorChange(u.current)}),o?null:_.jsx(J.div,{...r,ref:c})});Xo.displayName=Yo;var fn="PopperContent",[l1,d1]=Bo(fn),Zo=d.forwardRef((e,t)=>{var ve,L,ge,Se,Ae,xe;const{__scopePopper:n,side:o="bottom",sideOffset:r=0,align:a="center",alignOffset:i=0,arrowPadding:c=0,avoidCollisions:u=!0,collisionBoundary:l=[],collisionPadding:h=0,sticky:s="partial",hideWhenDetached:p=!1,updatePositionStrategy:y="optimized",onPlaced:g,...m}=e,x=Wo(fn,n),[v,k]=d.useState(null),M=de(t,Re=>k(Re)),[w,C]=d.useState(null),N=i1(w),E=(N==null?void 0:N.width)??0,$=(N==null?void 0:N.height)??0,z=o+(a!=="center"?"-"+a:""),D=typeof h=="number"?h:{top:0,right:0,bottom:0,left:0,...h},I=Array.isArray(l)?l:[l],H=I.length>0,O={padding:D,boundary:I.filter(f1),altBoundary:H},{refs:j,floatingStyles:W,placement:S,isPositioned:T,middlewareData:A}=Gd({strategy:"fixed",placement:z,whileElementsMounted:(...Re)=>Hd(...Re,{animationFrame:y==="always"}),elements:{reference:x.anchor},middleware:[Qd({mainAxis:r+$,alignmentAxis:i}),u&&Jd({mainAxis:!0,crossAxis:!1,limiter:s==="partial"?e1():void 0,...O}),u&&t1({...O}),n1({...O,apply:({elements:Re,rects:je,availableWidth:Tt,availableHeight:nt})=>{const{width:Te,height:ot}=je.reference,G=Re.floating.style;G.setProperty("--radix-popper-available-width",`${Tt}px`),G.setProperty("--radix-popper-available-height",`${nt}px`),G.setProperty("--radix-popper-anchor-width",`${Te}px`),G.setProperty("--radix-popper-anchor-height",`${ot}px`)}}),w&&r1({element:w,padding:c}),h1({arrowWidth:E,arrowHeight:$}),p&&o1({strategy:"referenceHidden",...O})]}),[F,q]=Qo(S),re=Ue(g);Ce(()=>{T&&(re==null||re())},[T,re]);const Le=(ve=A.arrow)==null?void 0:ve.x,P=(L=A.arrow)==null?void 0:L.y,B=((ge=A.arrow)==null?void 0:ge.centerOffset)!==0,[V,Z]=d.useState();return Ce(()=>{v&&Z(window.getComputedStyle(v).zIndex)},[v]),_.jsx("div",{ref:j.setFloating,"data-radix-popper-content-wrapper":"",style:{...W,transform:T?W.transform:"translate(0, -200%)",minWidth:"max-content",zIndex:V,"--radix-popper-transform-origin":[(Se=A.transformOrigin)==null?void 0:Se.x,(Ae=A.transformOrigin)==null?void 0:Ae.y].join(" "),...((xe=A.hide)==null?void 0:xe.referenceHidden)&&{visibility:"hidden",pointerEvents:"none"}},dir:e.dir,children:_.jsx(l1,{scope:n,placedSide:F,onArrowChange:C,arrowX:Le,arrowY:P,shouldHideArrow:B,children:_.jsx(J.div,{"data-side":F,"data-align":q,...m,ref:M,style:{...m.style,animation:T?void 0:"none"}})})})});Zo.displayName=fn;var Go="PopperArrow",u1={top:"bottom",right:"left",bottom:"top",left:"right"},Ko=d.forwardRef(function(t,n){const{__scopePopper:o,...r}=t,a=d1(Go,o),i=u1[a.placedSide];return _.jsx("span",{ref:a.onArrowChange,style:{position:"absolute",left:a.arrowX,top:a.arrowY,[i]:0,transformOrigin:{top:"",right:"0 0",bottom:"center 0",left:"100% 0"}[a.placedSide],transform:{top:"translateY(100%)",right:"translateY(50%) rotate(90deg) translateX(-50%)",bottom:"rotate(180deg)",left:"translateY(50%) rotate(-90deg) translateX(50%)"}[a.placedSide],visibility:a.shouldHideArrow?"hidden":void 0},children:_.jsx(s1,{...r,ref:n,style:{...r.style,display:"block"}})})});Ko.displayName=Go;function f1(e){return e!==null}var h1=e=>({name:"transformOrigin",options:e,fn(t){var x,v,k;const{placement:n,rects:o,middlewareData:r}=t,i=((x=r.arrow)==null?void 0:x.centerOffset)!==0,c=i?0:e.arrowWidth,u=i?0:e.arrowHeight,[l,h]=Qo(n),s={start:"0%",center:"50%",end:"100%"}[h],p=(((v=r.arrow)==null?void 0:v.x)??0)+c/2,y=(((k=r.arrow)==null?void 0:k.y)??0)+u/2;let g="",m="";return l==="bottom"?(g=i?s:`${p}px`,m=`${-u}px`):l==="top"?(g=i?s:`${p}px`,m=`${o.floating.height+u}px`):l==="right"?(g=`${-u}px`,m=i?s:`${y}px`):l==="left"&&(g=`${o.floating.width+u}px`,m=i?s:`${y}px`),{data:{x:g,y:m}}}});function Qo(e){const[t,n="center"]=e.split("-");return[t,n]}var p1=Uo,y1=Xo,m1=Zo,v1=Ko,g1=Object.freeze({position:"absolute",border:0,width:1,height:1,padding:0,margin:-1,overflow:"hidden",clip:"rect(0, 0, 0, 0)",whiteSpace:"nowrap",wordWrap:"normal"}),x1="VisuallyHidden",Jo=d.forwardRef((e,t)=>_.jsx(J.span,{...e,ref:t,style:{...g1,...e.style}}));Jo.displayName=x1;var k1=Jo,[At]=Qt("Tooltip",[qo]),Rt=qo(),er="TooltipProvider",b1=700,Gt="tooltip.open",[w1,hn]=At(er),tr=e=>{const{__scopeTooltip:t,delayDuration:n=b1,skipDelayDuration:o=300,disableHoverableContent:r=!1,children:a}=e,i=d.useRef(!0),c=d.useRef(!1),u=d.useRef(0);return d.useEffect(()=>{const l=u.current;return()=>window.clearTimeout(l)},[]),_.jsx(w1,{scope:t,isOpenDelayedRef:i,delayDuration:n,onOpen:d.useCallback(()=>{window.clearTimeout(u.current),i.current=!1},[]),onClose:d.useCallback(()=>{window.clearTimeout(u.current),u.current=window.setTimeout(()=>i.current=!0,o)},[o]),isPointerInTransitRef:c,onPointerInTransitChange:d.useCallback(l=>{c.current=l},[]),disableHoverableContent:r,children:a})};tr.displayName=er;var Je="Tooltip",[M1,tt]=At(Je),nr=e=>{const{__scopeTooltip:t,children:n,open:o,defaultOpen:r,onOpenChange:a,disableHoverableContent:i,delayDuration:c}=e,u=hn(Je,e.__scopeTooltip),l=Rt(t),[h,s]=d.useState(null),p=pt(),y=d.useRef(0),g=i??u.disableHoverableContent,m=c??u.delayDuration,x=d.useRef(!1),[v,k]=Jn({prop:o,defaultProp:r??!1,onChange:E=>{E?(u.onOpen(),document.dispatchEvent(new CustomEvent(Gt))):u.onClose(),a==null||a(E)},caller:Je}),M=d.useMemo(()=>v?x.current?"delayed-open":"instant-open":"closed",[v]),w=d.useCallback(()=>{window.clearTimeout(y.current),y.current=0,x.current=!1,k(!0)},[k]),C=d.useCallback(()=>{window.clearTimeout(y.current),y.current=0,k(!1)},[k]),N=d.useCallback(()=>{window.clearTimeout(y.current),y.current=window.setTimeout(()=>{x.current=!0,k(!0),y.current=0},m)},[m,k]);return d.useEffect(()=>()=>{y.current&&(window.clearTimeout(y.current),y.current=0)},[]),_.jsx(p1,{...l,children:_.jsx(M1,{scope:t,contentId:p,open:v,stateAttribute:M,trigger:h,onTriggerChange:s,onTriggerEnter:d.useCallback(()=>{u.isOpenDelayedRef.current?N():w()},[u.isOpenDelayedRef,N,w]),onTriggerLeave:d.useCallback(()=>{g?C():(window.clearTimeout(y.current),y.current=0)},[C,g]),onOpen:w,onClose:C,disableHoverableContent:g,children:n})})};nr.displayName=Je;var Kt="TooltipTrigger",or=d.forwardRef((e,t)=>{const{__scopeTooltip:n,...o}=e,r=tt(Kt,n),a=hn(Kt,n),i=Rt(n),c=d.useRef(null),u=de(t,c,r.onTriggerChange),l=d.useRef(!1),h=d.useRef(!1),s=d.useCallback(()=>l.current=!1,[]);return d.useEffect(()=>()=>document.removeEventListener("pointerup",s),[s]),_.jsx(y1,{asChild:!0,...i,children:_.jsx(J.button,{"aria-describedby":r.open?r.contentId:void 0,"data-state":r.stateAttribute,...o,ref:u,onPointerMove:Q(e.onPointerMove,p=>{p.pointerType!=="touch"&&!h.current&&!a.isPointerInTransitRef.current&&(r.onTriggerEnter(),h.current=!0)}),onPointerLeave:Q(e.onPointerLeave,()=>{r.onTriggerLeave(),h.current=!1}),onPointerDown:Q(e.onPointerDown,()=>{r.open&&r.onClose(),l.current=!0,document.addEventListener("pointerup",s,{once:!0})}),onFocus:Q(e.onFocus,()=>{l.current||r.onOpen()}),onBlur:Q(e.onBlur,r.onClose),onClick:Q(e.onClick,r.onClose)})})});or.displayName=Kt;var pn="TooltipPortal",[_1,C1]=At(pn,{forceMount:void 0}),rr=e=>{const{__scopeTooltip:t,forceMount:n,children:o,container:r}=e,a=tt(pn,t);return _.jsx(_1,{scope:t,forceMount:n,children:_.jsx(Ze,{present:n||a.open,children:_.jsx(en,{asChild:!0,container:r,children:o})})})};rr.displayName=pn;var Xe="TooltipContent",ar=d.forwardRef((e,t)=>{const n=C1(Xe,e.__scopeTooltip),{forceMount:o=n.forceMount,side:r="top",...a}=e,i=tt(Xe,e.__scopeTooltip);return _.jsx(Ze,{present:o||i.open,children:i.disableHoverableContent?_.jsx(sr,{side:r,...a,ref:t}):_.jsx(E1,{side:r,...a,ref:t})})}),E1=d.forwardRef((e,t)=>{const n=tt(Xe,e.__scopeTooltip),o=hn(Xe,e.__scopeTooltip),r=d.useRef(null),a=de(t,r),[i,c]=d.useState(null),{trigger:u,onClose:l}=n,h=r.current,{onPointerInTransitChange:s}=o,p=d.useCallback(()=>{c(null),s(!1)},[s]),y=d.useCallback((g,m)=>{const x=g.currentTarget,v={x:g.clientX,y:g.clientY},k=T1(v,x.getBoundingClientRect()),M=P1(v,k),w=$1(m.getBoundingClientRect()),C=D1([...M,...w]);c(C),s(!0)},[s]);return d.useEffect(()=>()=>p(),[p]),d.useEffect(()=>{if(u&&h){const g=x=>y(x,h),m=x=>y(x,u);return u.addEventListener("pointerleave",g),h.addEventListener("pointerleave",m),()=>{u.removeEventListener("pointerleave",g),h.removeEventListener("pointerleave",m)}}},[u,h,y,p]),d.useEffect(()=>{if(i){const g=m=>{const x=m.target,v={x:m.clientX,y:m.clientY},k=(u==null?void 0:u.contains(x))||(h==null?void 0:h.contains(x)),M=!O1(v,i);k?p():M&&(p(),l())};return document.addEventListener("pointermove",g),()=>document.removeEventListener("pointermove",g)}},[u,h,i,l,p]),_.jsx(sr,{...e,ref:a})}),[N1,S1]=At(Je,{isInside:!1}),A1=$c("TooltipContent"),sr=d.forwardRef((e,t)=>{const{__scopeTooltip:n,children:o,"aria-label":r,onEscapeKeyDown:a,onPointerDownOutside:i,...c}=e,u=tt(Xe,n),l=Rt(n),{onClose:h}=u;return d.useEffect(()=>(document.addEventListener(Gt,h),()=>document.removeEventListener(Gt,h)),[h]),d.useEffect(()=>{if(u.trigger){const s=p=>{const y=p.target;y!=null&&y.contains(u.trigger)&&h()};return window.addEventListener("scroll",s,{capture:!0}),()=>window.removeEventListener("scroll",s,{capture:!0})}},[u.trigger,h]),_.jsx(Jt,{asChild:!0,disableOutsidePointerEvents:!1,onEscapeKeyDown:a,onPointerDownOutside:i,onFocusOutside:s=>s.preventDefault(),onDismiss:h,children:_.jsxs(m1,{"data-state":u.stateAttribute,...l,...c,ref:t,style:{...c.style,"--radix-tooltip-content-transform-origin":"var(--radix-popper-transform-origin)","--radix-tooltip-content-available-width":"var(--radix-popper-available-width)","--radix-tooltip-content-available-height":"var(--radix-popper-available-height)","--radix-tooltip-trigger-width":"var(--radix-popper-anchor-width)","--radix-tooltip-trigger-height":"var(--radix-popper-anchor-height)"},children:[_.jsx(A1,{children:o}),_.jsx(N1,{scope:n,isInside:!0,children:_.jsx(k1,{id:u.contentId,role:"tooltip",children:r||o})})]})})});ar.displayName=Xe;var ir="TooltipArrow",R1=d.forwardRef((e,t)=>{const{__scopeTooltip:n,...o}=e,r=Rt(n);return S1(ir,n).isInside?null:_.jsx(v1,{...r,...o,ref:t})});R1.displayName=ir;function T1(e,t){const n=Math.abs(t.top-e.y),o=Math.abs(t.bottom-e.y),r=Math.abs(t.right-e.x),a=Math.abs(t.left-e.x);switch(Math.min(n,o,r,a)){case a:return"left";case r:return"right";case n:return"top";case o:return"bottom";default:throw new Error("unreachable")}}function P1(e,t,n=5){const o=[];switch(t){case"top":o.push({x:e.x-n,y:e.y+n},{x:e.x+n,y:e.y+n});break;case"bottom":o.push({x:e.x-n,y:e.y-n},{x:e.x+n,y:e.y-n});break;case"left":o.push({x:e.x+n,y:e.y-n},{x:e.x+n,y:e.y+n});break;case"right":o.push({x:e.x-n,y:e.y-n},{x:e.x-n,y:e.y+n});break}return o}function $1(e){const{top:t,right:n,bottom:o,left:r}=e;return[{x:r,y:t},{x:n,y:t},{x:n,y:o},{x:r,y:o}]}function O1(e,t){const{x:n,y:o}=e;let r=!1;for(let a=0,i=t.length-1;a<t.length;i=a++){const c=t[a],u=t[i],l=c.x,h=c.y,s=u.x,p=u.y;h>o!=p>o&&n<(s-l)*(o-h)/(p-h)+l&&(r=!r)}return r}function D1(e){const t=e.slice();return t.sort((n,o)=>n.x<o.x?-1:n.x>o.x?1:n.y<o.y?-1:n.y>o.y?1:0),L1(t)}function L1(e){if(e.length<=1)return e.slice();const t=[];for(let o=0;o<e.length;o++){const r=e[o];for(;t.length>=2;){const a=t[t.length-1],i=t[t.length-2];if((a.x-i.x)*(r.y-i.y)>=(a.y-i.y)*(r.x-i.x))t.pop();else break}t.push(r)}t.pop();const n=[];for(let o=e.length-1;o>=0;o--){const r=e[o];for(;n.length>=2;){const a=n[n.length-1],i=n[n.length-2];if((a.x-i.x)*(r.y-i.y)>=(a.y-i.y)*(r.x-i.x))n.pop();else break}n.push(r)}return n.pop(),t.length===1&&n.length===1&&t[0].x===n[0].x&&t[0].y===n[0].y?t:t.concat(n)}var Sf=tr,Af=nr,Rf=or,Tf=rr,Pf=ar;export{ju as $,F1 as A,tu as B,fu as C,mu as D,vu as E,gu as F,xu as G,ku as H,bu as I,wu as J,Su as K,Mu as L,Cu as M,_u as N,Eu as O,Nu as P,Au as Q,Ru as R,Tu as S,Nf as T,$u as U,Pu as V,Ou as W,Du as X,Lu as Y,_f as Z,Pf as _,V1 as a,U0 as a$,zu as a0,Iu as a1,Hu as a2,Ef as a3,Fu as a4,Vu as a5,Bu as a6,qu as a7,Uu as a8,Wu as a9,x0 as aA,k0 as aB,b0 as aC,w0 as aD,C0 as aE,M0 as aF,_0 as aG,E0 as aH,N0 as aI,S0 as aJ,A0 as aK,R0 as aL,T0 as aM,P0 as aN,$0 as aO,O0 as aP,D0 as aQ,L0 as aR,j0 as aS,H0 as aT,z0 as aU,I0 as aV,F0 as aW,V0 as aX,B0 as aY,q0 as aZ,W0 as a_,c0 as aa,Yu as ab,Xu as ac,Zu as ad,Gu as ae,Ku as af,Qu as ag,Ju as ah,e0 as ai,n0 as aj,t0 as ak,r0 as al,o0 as am,a0 as an,s0 as ao,i0 as ap,l0 as aq,d0 as ar,p0 as as,u0 as at,f0 as au,h0 as av,y0 as aw,m0 as ax,v0 as ay,g0 as az,q1 as b,H1 as b$,Y0 as b0,Z0 as b1,X0 as b2,K0 as b3,G0 as b4,Q0 as b5,J0 as b6,t2 as b7,e2 as b8,n2 as b9,Af as bA,_2 as bB,C2 as bC,E2 as bD,N2 as bE,S2 as bF,A2 as bG,T2 as bH,R2 as bI,P2 as bJ,$2 as bK,O2 as bL,D2 as bM,L2 as bN,z2 as bO,j2 as bP,H2 as bQ,I2 as bR,F2 as bS,V2 as bT,B2 as bU,q2 as bV,W2 as bW,U2 as bX,Y2 as bY,X2 as bZ,Cf as b_,o2 as ba,r2 as bb,Mf as bc,a2 as bd,s2 as be,i2 as bf,c2 as bg,u2 as bh,l2 as bi,d2 as bj,f2 as bk,h2 as bl,p2 as bm,y2 as bn,v2 as bo,m2 as bp,g2 as bq,x2 as br,k2 as bs,wf as bt,Tf as bu,b2 as bv,Sf as bw,w2 as bx,M2 as by,bf as bz,B1 as c,Z2 as c0,G2 as c1,K2 as c2,Q2 as c3,J2 as c4,ef as c5,Rf as c6,tf as c7,nf as c8,of as c9,rf as ca,af as cb,cf as cc,sf as cd,lf as ce,df as cf,uf as cg,ff as ch,hf as ci,pf as cj,yf as ck,mf as cl,vf as cm,gf as cn,xf as co,I1 as cp,U1 as d,W1 as e,Y1 as f,Z1 as g,X1 as h,J1 as i,G1 as j,K1 as k,Q1 as l,eu as m,nu as n,ou as o,ru as p,au as q,su as r,iu as s,cu as t,lu as u,du as v,uu as w,hu as x,pu as y,yu as z};
