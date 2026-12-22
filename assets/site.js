/* LexBoosT OS — comportements communs (index.html + changelog.html) */
(function () {
    'use strict';
    var root = document.documentElement;
    var $ = function (s, c) { return (c || document).querySelector(s); };
    var $$ = function (s, c) { return Array.prototype.slice.call((c || document).querySelectorAll(s)); };
    /* Choix du projet : les animations jouent même si Windows les désactive (prefers-reduced-motion ignoré) */
    var store = {
        get: function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
        set: function (k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
    };

    /* ── Langue ── */
    function setLang(lang) {
        root.lang = lang;
        root.classList.toggle('show-fr', lang === 'fr');
        store.set('lexboost-lang', lang);
        $$('.lang button').forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.lang === lang)); });
        $$('[data-ph-fr]').forEach(function (i) {
            var t = i.getAttribute('data-ph-' + lang);
            i.placeholder = t;
            i.setAttribute('aria-label', t);
        });
    }
    $$('.lang button').forEach(function (b) { b.addEventListener('click', function () { setLang(b.dataset.lang); }); });
    setLang(store.get('lexboost-lang') === 'fr' ? 'fr' : 'en');

    /* ── Menu mobile ── */
    var burger = $('.burger'), links = $('.nav-links');
    if (burger && links) {
        var toggle = function (open) { links.classList.toggle('open', open); burger.setAttribute('aria-expanded', String(open)); };
        burger.addEventListener('click', function () { toggle(!links.classList.contains('open')); });
        links.addEventListener('click', function (e) { if (e.target.closest('a')) toggle(false); });
        document.addEventListener('keydown', function (e) { if (e.key === 'Escape') toggle(false); });
    }

    /* ── Halo : 200 processus sur Windows 11 stock, 55 sur LexBoosT OS ── */
    (function () {
        var halo = $('.halo');
        if (!halo) return;
        var svg = $('svg', halo), NS = svg.namespaceURI, wolf = $('.wolf', halo), stage = $('.halo-stage', halo);
        var stops = [[139, 92, 246], [168, 85, 247], [249, 115, 22], [239, 68, 68], [139, 92, 246]];
        function tint(t) {
            var p = t * (stops.length - 1), i = Math.min(Math.floor(p), stops.length - 2), f = p - i;
            return 'rgb(' + stops[i].map(function (v, k) { return Math.round(v + (stops[i + 1][k] - v) * f); }).join(',') + ')';
        }
        /* Un <svg> par anneau : chacun tourne sur sa propre couche GPU */
        [[55, 178], [69, 210], [76, 242]].forEach(function (ring, r) {
            var layer = r ? svg.cloneNode(false) : svg;
            if (r) stage.insertBefore(layer, wolf);
            for (var i = 0; i < ring[0]; i++) {
                var t = i / ring[0], el = document.createElementNS(NS, 'rect');
                el.setAttribute('x', -3); el.setAttribute('y', -ring[1] - 11);
                el.setAttribute('width', 6); el.setAttribute('height', 22); el.setAttribute('rx', 3);
                el.setAttribute('transform', 'rotate(' + (t * 360) + ')');
                el.style.fill = tint(t);
                if (r) { el.setAttribute('class', 'extra'); el.style.setProperty('--d', (t * .9 + (2 - r) * .12).toFixed(3) + 's'); }
                el.style.setProperty('--in', (t * .6 + r * .12).toFixed(3) + 's');
                layer.appendChild(el);
            }
        });
        var btns = $$('.halo-switch button', halo);
        function set(lean) {
            halo.classList.toggle('lean', lean);
            btns.forEach(function (b) { b.setAttribute('aria-pressed', String((b.dataset.state === 'lean') === lean)); });
            wolf.classList.remove('flash');
            if (lean) { void wolf.offsetWidth; wolf.classList.add('flash'); }
        }
        new IntersectionObserver(function (e) { halo.classList.toggle('off', !e[0].isIntersecting); }).observe(halo);
        if (window.matchMedia('(hover: hover)').matches) {
            var hero = $('.hero');
            hero.addEventListener('pointermove', function (e) {
                var b = stage.getBoundingClientRect();
                var x = (e.clientX - b.left - b.width / 2) / window.innerWidth, y = (e.clientY - b.top - b.height / 2) / window.innerHeight;
                stage.style.setProperty('--ry', (x * 16).toFixed(2) + 'deg');
                stage.style.setProperty('--rx', (-y * 14).toFixed(2) + 'deg');
            });
            hero.addEventListener('pointerleave', function () { stage.style.removeProperty('--rx'); stage.style.removeProperty('--ry'); });
        }
        var timer = null;
        btns.forEach(function (b) { b.addEventListener('click', function () { clearTimeout(timer); set(b.dataset.state === 'lean'); }); });
        set(false);
        timer = setTimeout(function () { set(true); }, 1500);
    })();

    /* ── Entrées au défilement et compteurs ── */
    function countUp(el) {
        var m = el.textContent.match(/^(\D*)(\d+)(.*)$/);
        if (!m) return;
        var end = +m[2], full = el.textContent, t0 = null;
        requestAnimationFrame(function step(t) {
            if (t0 === null) t0 = t;
            var p = Math.min((t - t0) / 1100, 1);
            el.textContent = p < 1 ? m[1] + Math.round(end * (1 - Math.pow(1 - p, 3))) + m[3] : full;
            if (p < 1) requestAnimationFrame(step);
        });
    }
    (function () {
        if (!('IntersectionObserver' in window)) return;
        var seen = $$('.head, .perf-row, .feature, .show, .steps li, .stats dd');
        if (!seen.length) return;
        $$('.feature').forEach(function (f) { $$('li', f).forEach(function (li, i) { li.style.setProperty('--i', i); }); });
        $$('.perf-row').forEach(function (r, i) { r.style.setProperty('--d', (i % 2) * .1 + 's'); });
        seen.forEach(function (el) { el.classList.add('see'); });
        root.classList.add('anim');
        var io = new IntersectionObserver(function (list) {
            list.forEach(function (e) {
                if (!e.isIntersecting) return;
                io.unobserve(e.target);
                e.target.classList.add('in');
                if (e.target.tagName === 'DD') countUp(e.target);
                else if (e.target.classList.contains('perf-row')) countUp($('.gain', e.target));
            });
        }, { rootMargin: '0px 0px -8% 0px' });
        seen.forEach(function (el) { io.observe(el); });
    })();

    /* ── Lien actif dans le menu ── */
    (function () {
        var map = $$('.nav-links a[href^="#"]').map(function (a) { return [a, $(a.getAttribute('href'))]; });
        if (!map.length) return;
        function spy() {
            var cur = null;
            map.forEach(function (m) { if (m[1].getBoundingClientRect().top < window.innerHeight * .4) cur = m[0]; });
            map.forEach(function (m) { if (m[0] === cur) m[0].setAttribute('aria-current', 'true'); else m[0].removeAttribute('aria-current'); });
        }
        window.addEventListener('scroll', spy, { passive: true });
        spy();
    })();

    /* ── Compteur de téléchargements (API GitHub, cache 5 min) ── */
    (function () {
        var el = $('#dl-count');
        if (!el) return;
        var key = 'lexboost-dl-count';
        function show(n) { el.textContent = n >= 1000 ? (n / 1000).toFixed(1).replace('.0', '') + 'k' : String(n); }
        try {
            var cached = JSON.parse(store.get(key));
            if (cached && Date.now() - cached.ts < 300000) { show(cached.count); return; }
        } catch (e) {}
        fetch('https://api.github.com/repos/LexBoosT/LexBoosT_OS/releases?per_page=100')
            .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
            .then(function (releases) {
                var total = 0;
                releases.forEach(function (rel) {
                    rel.assets.forEach(function (a) { if (a.name === 'LexBoosT_OS.apbx') total += a.download_count; });
                });
                store.set(key, JSON.stringify({ count: total, ts: Date.now() }));
                show(total);
            })
            .catch(function () { el.textContent = '---'; });
    })();

    /* ── Galerie Tweaks & Tools ── */
    (function () {
        var show = $('.show');
        if (!show) return;
        var main = $('.show-main img', show), thumbs = $$('.thumbs button', show), strip = $('.thumbs', show), zoom = $('.zoom');
        var idx = 0, timer = null, stopped = false, seen = false;
        function go(i, user) {
            var dir = i < idx ? -1 : 1;
            idx = (i + thumbs.length) % thumbs.length;
            var src = $('img', thumbs[idx]);
            main.src = src.getAttribute('src');
            main.alt = src.alt;
            main.animate([{ opacity: 0, transform: 'translateX(' + dir * 28 + 'px)' }, { opacity: 1, transform: 'none' }], { duration: 380, easing: 'cubic-bezier(.2,.8,.2,1)' });
            thumbs.forEach(function (b, k) { b.setAttribute('aria-current', String(k === idx)); });
            var b = thumbs[idx];
            strip.scrollTo({ left: b.offsetLeft - strip.offsetLeft - (strip.clientWidth - b.offsetWidth) / 2, behavior: 'smooth' });
            if (user) { stopped = true; pause(); }
        }
        function pause() { clearInterval(timer); timer = null; }
        function play() { if (!stopped && seen && !timer) timer = setInterval(function () { go(idx + 1); }, 4000); }
        thumbs.forEach(function (b, k) { b.addEventListener('click', function () { go(k, true); }); });
        $('.prev', show).addEventListener('click', function () { go(idx - 1, true); });
        $('.next', show).addEventListener('click', function () { go(idx + 1, true); });
        show.addEventListener('mouseenter', pause);
        show.addEventListener('mouseleave', play);
        show.addEventListener('focusin', pause);
        show.addEventListener('focusout', play);
        $('.show-main', show).addEventListener('click', function () {
            stopped = true; pause();
            var img = $('img', zoom); img.src = main.src; img.alt = main.alt;
            zoom.showModal();
            zoom.animate([{ opacity: 0, transform: 'scale(.94)' }, { opacity: 1, transform: 'none' }], { duration: 240, easing: 'ease-out' });
        });
        zoom.addEventListener('click', function () { zoom.close(); });
        new IntersectionObserver(function (e) { seen = e[0].isIntersecting; if (seen) play(); else pause(); }, { threshold: .3 }).observe(show);
    })();

    /* ── Changelog : recherche, filtres, lignes dépliables ── */
    (function () {
        var list = $('.cl-list');
        if (!list) return;
        var rels = $$('.rel', list), items = $$('.log li', list), chips = $$('.chip[data-type]');
        var input = $('.cl-search input'), empty = $('.cl-empty'), rail = $$('.rail a'), all = $('.chip-all');
        var text = items.map(function (li) { return li.textContent.toLowerCase(); });
        var initial = $$('details', list).map(function (d) { return [d, d.open]; });
        var filtering = false;

        /* Une ligne n'est cliquable que si son texte est réellement coupé. */
        function measure(scope) {
            $$('.log li', scope).forEach(function (li) {
                var p = $('p', li);
                if (li.classList.contains('open') || !p.offsetParent) return;
                var cut = p.scrollHeight > p.clientHeight + 2;
                li.classList.toggle('more', cut);
                if (cut) { li.tabIndex = 0; li.setAttribute('role', 'button'); li.setAttribute('aria-expanded', 'false'); }
                else { li.removeAttribute('tabindex'); li.removeAttribute('role'); li.removeAttribute('aria-expanded'); }
            });
        }
        function flip(li) {
            var p = $('p', li), from = p.offsetHeight;
            var open = li.classList.toggle('open');
            p.animate([{ height: from + 'px', overflow: 'hidden' }, { height: p.offsetHeight + 'px', overflow: 'hidden' }], { duration: 220, easing: 'cubic-bezier(.2,.8,.2,1)' });
            li.setAttribute('aria-expanded', String(open));
        }
        list.addEventListener('click', function (e) {
            var li = e.target.closest('.log li.more');
            if (li && !String(window.getSelection())) flip(li);
        });
        list.addEventListener('keydown', function (e) {
            if ((e.key === 'Enter' || e.key === ' ') && e.target.matches('.log li.more')) { e.preventDefault(); flip(e.target); }
        });
        /* Cascade sur les premières lignes d'une version ou section qu'on ouvre */
        function cascade(scope) {
            if (list.classList.contains('instant')) return;
            $$('.log li:not([hidden])', scope).filter(function (li) { return li.closest('details').open; }).slice(0, 16).forEach(function (li, i) {
                li.animate([{ opacity: 0, transform: 'translateX(-10px)' }, { opacity: 1, transform: 'none' }], { duration: 320, delay: i * 22, easing: 'cubic-bezier(.2,.8,.2,1)', fill: 'backwards' });
            });
        }
        list.addEventListener('click', function (e) {
            var s = e.target.closest('summary');
            if (s && !s.parentNode.open) requestAnimationFrame(function () { cascade(s.parentNode); });
        });
        rail.forEach(function (a, i) { a.style.setProperty('--i', i); });
        list.addEventListener('toggle', function (e) { if (e.target.open) measure(e.target); }, true);
        var rt; window.addEventListener('resize', function () { clearTimeout(rt); rt = setTimeout(function () { measure(list); }, 150); });
        if (document.fonts && document.fonts.ready) document.fonts.ready.then(function () { measure(list); });
        measure(list);

        /* Recherche, « tout déplier » et saut de version : ouverture immédiate, sans animation */
        var it;
        function instant() {
            list.classList.add('instant');
            clearTimeout(it); it = setTimeout(function () { list.classList.remove('instant'); }, 250);
        }

        /* Surligne les mots cherchés (sans toucher au DOM) */
        function mark(words) {
            if (!window.CSS || !CSS.highlights) return;
            CSS.highlights.delete('found');
            if (!words.length) return;
            var ranges = [];
            $$('.log li:not([hidden]) p', list).forEach(function (p) {
                var walk = document.createTreeWalker(p, NodeFilter.SHOW_TEXT), node;
                while ((node = walk.nextNode())) {
                    var s = node.data.toLowerCase();
                    words.forEach(function (w) {
                        for (var i = s.indexOf(w); i !== -1; i = s.indexOf(w, i + w.length)) {
                            var r = new Range(); r.setStart(node, i); r.setEnd(node, i + w.length); ranges.push(r);
                        }
                    });
                }
            });
            CSS.highlights.set('found', new Highlight(...ranges));
        }

        function apply() {
            var q = input.value.trim().toLowerCase().split(/\s+/).filter(Boolean);
            var types = chips.filter(function (c) { return c.getAttribute('aria-pressed') === 'true'; }).map(function (c) { return c.dataset.type; });
            var total = 0;
            instant();
            items.forEach(function (li, i) {
                var ok = (!types.length || types.some(function (t) { return li.classList.contains(t); })) &&
                    q.every(function (w) { return text[i].indexOf(w) !== -1; });
                li.hidden = !ok;
                if (ok) total++;
            });
            $$('.log', list).forEach(function (ul) {
                var none = !$('li:not([hidden])', ul), h = ul.previousElementSibling;
                ul.hidden = none;
                if (h && h.tagName === 'H4') h.hidden = none;
            });
            $$('.grp', list).forEach(function (g) {
                var n = $$('li:not([hidden])', g).length;
                g.hidden = !n;
                $('summary small', g).textContent = n;
            });
            rels.forEach(function (r) {
                var n = $$('li:not([hidden])', r).length, a = $('.rail a[href="#' + r.id + '"]');
                r.hidden = !n;
                a.classList.toggle('none', !n);
                $('small', a).textContent = n;
            });
            if (q.length) $$('details', list).forEach(function (d) { d.open = !d.hidden; });
            else if (filtering) initial.forEach(function (p) { p[0].open = p[1]; });
            filtering = q.length > 0;
            empty.hidden = total > 0;
            all.hidden = q.length > 0;
            list.classList.toggle('searching', q.length > 0);
            mark(q);
            syncAll();
            measure(list);
        }
        input.addEventListener('input', apply);
        chips.forEach(function (c) {
            c.addEventListener('click', function () { c.setAttribute('aria-pressed', String(c.getAttribute('aria-pressed') !== 'true')); apply(); });
        });
        $('button', empty).addEventListener('click', function () {
            input.value = ''; chips.forEach(function (c) { c.setAttribute('aria-pressed', 'false'); }); apply(); input.focus();
        });

        function syncAll() { all.setAttribute('aria-pressed', String(rels.every(function (r) { return r.open; }))); }
        all.addEventListener('click', function () {
            var open = all.getAttribute('aria-pressed') !== 'true';
            instant();
            rels.forEach(function (r) { r.open = open; });
            all.setAttribute('aria-pressed', String(open));
        });
        rels.forEach(function (r) { r.addEventListener('toggle', syncAll); });

        /* Rail des versions */
        function jump(id) {
            var r = document.getElementById(id);
            if (!r || !r.classList.contains('rel')) return;
            instant();
            r.open = true;
            r.scrollIntoView();
        }
        rail.forEach(function (a) {
            a.addEventListener('click', function (e) {
                e.preventDefault();
                history.replaceState(null, '', a.getAttribute('href'));
                jump(a.getAttribute('href').slice(1));
            });
        });
        function spy() {
            var cur = rels[0];
            rels.forEach(function (r) { if (!r.hidden && r.getBoundingClientRect().top < 190) cur = r; });
            rail.forEach(function (a) { a.setAttribute('aria-current', String(a.getAttribute('href') === '#' + cur.id)); });
        }
        window.addEventListener('scroll', spy, { passive: true });
        spy();
        if (location.hash) jump(decodeURIComponent(location.hash.slice(1)));
    })();
})();
