/* Pageswell: untrusted article data is parsed inertly, sanitized, and inserted once. */
(function () {
    'use strict';
    function decode(value) {
        return new TextDecoder('utf-8', {fatal: true}).decode(Uint8Array.from(atob(value), c => c.charCodeAt(0)));
    }
    function webURL(value, base) {
        if (!value) return null;
        try {
            const url = new URL(value, base || undefined);
            return (url.protocol === 'http:' || url.protocol === 'https:') && !url.username && !url.password ? url.href : null;
        } catch (_) { return null; }
    }
    function render(target, payload, original, allowOriginal) {
        if (!target || !window.DOMPurify || !DOMPurify.isSupported || DOMPurify.version !== '3.5.0') return false;
        const base = webURL(decode(original));
        const inert = document.createElement('template');
        inert.innerHTML = decode(payload);
        // Preserve legacy inert TeX script data as ordinary text; never retain script nodes.
        inert.content.querySelectorAll('script[type="math/tex"],script[type="math/tex; mode=display"]').forEach(node => {
            const display = node.getAttribute('type').includes('mode=display');
            node.replaceWith(document.createTextNode((display ? '$$' : '\\(') + node.textContent + (display ? '$$' : '\\)')));
        });
        // Remove active/remote-load surfaces while still in the inert tree. Keep readable text.
        inert.content.querySelectorAll('iframe,frame,frameset,object,embed,portal,link,meta,base,style,script,template,svg,form,input,button,select,textarea,video,audio,source,track').forEach(node => node.remove());
        for (const node of inert.content.querySelectorAll('*')) {
            const tag = node.localName;
            let href = tag === 'a' ? node.getAttribute('href') : null;
            let src = tag === 'img' ? (node.getAttribute('data-src') || node.getAttribute('data-original') || node.getAttribute('src')) : null;
            for (const a of Array.from(node.attributes)) {
                const name = a.name.toLowerCase();
                if (name.startsWith('on') || name.startsWith('data-') || ['href','xlink:href','src','srcset','style','ping','action','formaction','poster','background','srcdoc','target','download','name','is','autofocus','contenteditable','xmlns'].includes(name)) node.removeAttribute(a.name);
            }
            if (tag === 'a') {
                if (allowOriginal && href === 'reader-action://original') node.setAttribute('href', href);
                else if (href && href.startsWith('#')) node.setAttribute('href', href);
                else {
                    href = webURL(href, base);
                    if (href) node.setAttribute('href', href);
                }
            }
            if (tag === 'img') {
                if (Number(node.getAttribute('width')) === 1 || Number(node.getAttribute('height')) === 1) { node.remove(); continue; }
                // The existing native image cache uses innerhttp(s). Never allow arbitrary local files.
                if (src && /^innerhttps?:\/\//i.test(src)) src = src.slice(5);
                const url = webURL(src, base);
                if (url) node.setAttribute('src', 'inner' + url);
                else if (src && /^data:image\/(?:png|jpeg|gif|webp);base64,[a-z0-9+/=]+$/i.test(src) && src.length <= 2*1024*1024) node.setAttribute('src', src);
            }
        }
        const config = {
            RETURN_DOM_FRAGMENT: true,
            USE_PROFILES: {html: true, mathMl: true},
            FORBID_TAGS: ['form','input','button','select','textarea','iframe','object','embed','base','meta','link','style','script','template','video','audio','source','track'],
            FORBID_ATTR: ['style','srcset','ping','action','formaction','srcdoc','poster','background','target','download','name','is','autofocus','contenteditable'],
            ALLOW_DATA_ATTR: false,
            ALLOWED_URI_REGEXP: /^(?:https?:\/\/|innerhttps?:\/\/|reader-action:\/\/original$|#)/i,
            SANITIZE_NAMED_PROPS: true
        };
        const safe = DOMPurify.sanitize(inert.innerHTML, config);
        // Prefix anchors consistently with DOMPurify's named-property isolation.
        for (const a of safe.querySelectorAll('a[href^="#"]')) {
            const value = a.getAttribute('href');
            if (value.length > 1) a.setAttribute('href', '#user-content-' + value.slice(1));
        }
        target.appendChild(safe);
        return true;
    }
    // Bundled help documents have a separate, narrowly scoped link/image policy.
    function renderMarkdown(target, payload) {
        if (!target || !window.marked || !window.DOMPurify || !DOMPurify.isSupported || DOMPurify.version !== '3.5.0') return false;
        const inert = document.createElement('template');
        inert.innerHTML = marked.parse(decode(payload), {async: false});
        const safe = DOMPurify.sanitize(inert.innerHTML, {
            RETURN_DOM_FRAGMENT: true, USE_PROFILES: {html: true},
            FORBID_TAGS: ['script','style','iframe','object','embed','form','input','button','select','textarea','base','meta','link','template','video','audio','source','track'],
            FORBID_ATTR: ['style','srcset','ping','action','formaction','srcdoc','poster','background','target','download','name','is','autofocus','contenteditable'],
            ALLOW_DATA_ATTR: false, SANITIZE_NAMED_PROPS: true,
            ALLOWED_URI_REGEXP: /^(?:https?:\/\/|innerhttps?:\/\/|#|[1-7]@2x\.png$)/i
        });
        for (const a of safe.querySelectorAll('a[href]')) {
            const href = a.getAttribute('href');
            if (href.startsWith('#')) { if (href.length > 1) a.setAttribute('href', '#user-content-' + href.slice(1)); }
            else if (!webURL(href.replace(/^inner(?=https?:\/\/)/i, ''))) a.removeAttribute('href');
        }
        for (const img of safe.querySelectorAll('img')) {
            if (!/^[1-7]@2x\.png$/.test(img.getAttribute('src') || '')) img.removeAttribute('src');
        }
        target.replaceChildren(safe);
        return true;
    }
    window.PageswellRenderMarkdown = renderMarkdown;
    window.PageswellRenderArticle = render;
})();
