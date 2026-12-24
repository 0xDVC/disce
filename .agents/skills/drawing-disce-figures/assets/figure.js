// Disce figure kit: the Show Me runtime. DisceFigure.mount(element, figure) builds the panel and runs one figure
// through its phases: ask (the setting and a question about it), retry (after a wrong first answer: a hint and one
// more pick), run (the model plays out) and done (the verdict, the book's sentence, and one value to change). The
// figure describes its model and its drawing; the runtime owns the words around it, the controls and the clock.
//
// A figure runs in one of two ways. A timed figure (`holds`) plays continuous model time and pauses on the moments
// that matter, like the caravan. A stepped figure (`steps`) is a mechanism told in steps, like a key exchange: the
// reader moves through it with Next and Back (or the arrow keys), at their own pace, and each step eases in.
;(() => {
	const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches
	const ease = (x) => 1 - Math.pow(1 - x, 3)

	// How large the panel is set, from its width: 1 in a pane at its usual 460 points or narrower, up to 1.6 at its
	// widest. The words and controls, the drawing and the names over it all grow by it, so a wider pane is easier to
	// read instead of emptier.
	const scaleAt = (width) => Math.min(1.6, Math.max(1, 1 + ((width - 460) / 300) * 0.6))

	// How much two boxes cover each other, in square pixels. Boxes that only touch don't.
	const overlap = (a, b) => {
		const w = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x), h = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y)
		return w > 1 && h > 1 ? w * h : 0
	}

	// What text laid over the drawing must not cover, as boxes in the stage's pixels: every value written in it (a chip
	// or bit tile with its text, or a text on its own), with its words, and every part small enough to read as an
	// object. A shadow, a line, a road or a backdrop isn't one.
	function solidsIn(svg, o, W, H) {
		const out = [], seen = new Set(), box = new Map()
		const rect = (el) => box.get(el) || box.set(el, el.getBoundingClientRect()).get(el)
		const small = (el) => rect(el).width <= W * 0.5 && rect(el).height <= H * 0.6
		const add = (el, text, bare) => {
			if (seen.has(el)) return
			seen.add(el)
			const r = rect(el)
			if (r.width >= 2 && r.height >= 2) out.push({ x: r.left - o.left, y: r.top - o.top, w: r.width, h: r.height, text, bare })
		}
		// bare: text standing on its own, such as an axis name, rather than a value on a chip or tile.
		for (const t of svg.querySelectorAll('text')) {
			const host = t.closest('g[filter]')
			const el = host && small(host) ? host : t
			add(el, el.textContent.trim() || '…', el === t)
		}
		for (const el of svg.querySelectorAll('g[filter], rect, ellipse, circle, polygon, path[fill]')) {
			if (el.closest('defs, mask, clipPath, pattern, marker')) continue
			const host = el.tagName === 'g' ? null : el.closest('g[filter]')
			if (host && small(host)) continue // part of a part already counted whole
			if ((el.getAttribute('filter') || '').includes('fig-soft') || el.getAttribute('fill') === 'none') continue
			if (small(el)) add(el, null)
		}
		return out
	}

	// The lines a name or the meter must not sit on, such as a plotted curve, an axis or a cable, as points every few
	// pixels along each, in the stage's pixels. Text across a line can't be read, though the line itself covers
	// nothing. A line inside a small part is the part's own detail, and the part is already solid.
	function linesIn(svg, o, W, H, z) {
		const out = []
		for (const el of svg.querySelectorAll('path, line, polyline')) {
			if (el.closest('defs, mask, clipPath, pattern, marker')) continue
			const host = el.closest('g[filter]')?.getBoundingClientRect()
			if (host && host.width <= W * 0.5 && host.height <= H * 0.6) continue
			const cs = getComputedStyle(el)
			if (cs.fill !== 'none' || cs.stroke === 'none' || +cs.strokeOpacity === 0 || +cs.opacity === 0) continue
			const m = el.getScreenCTM(), len = el.getTotalLength()
			if (!m || !(len > 0)) continue
			const n = Math.min(400, Math.ceil((len * Math.hypot(m.a, m.b)) / (3 * z)))
			for (let i = 0; i <= n; i++) {
				const p = el.getPointAtLength((len * i) / n), q = new DOMPoint(p.x, p.y).matrixTransform(m)
				out.push({ x: q.x - o.left, y: q.y - o.top })
			}
		}
		return out
	}

	// The symbols that lead a verdict, drawn as SF Symbols draws checkmark.circle.fill and lightbulb.
	const SYM = {
		right: `<svg class="fig-sym" viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="9.5" fill="var(--right)"/><path d="M5.9 10.3l2.7 2.7 5.5-5.9" fill="none" stroke="#fff" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
		hint: `<svg class="fig-sym" viewBox="0 0 20 20" aria-hidden="true"><path d="M10 1.6a6 6 0 0 0-3.6 10.8c.7.5 1.1 1.2 1.1 2V15h5v-.6c0-.8.4-1.5 1.1-2A6 6 0 0 0 10 1.6z" fill="var(--ink-2)"/><path d="M7.9 17h4.2M8.6 19h2.8" stroke="var(--ink-2)" stroke-width="1.5" stroke-linecap="round"/></svg>`,
	}

	function mount(root, f) {
		const stepped = Array.isArray(f.steps)
		const n = stepped ? f.steps.length : 0
		// The panel eases in when it opens instead of popping in once its page has loaded.
		root.classList.add('fig', 'fig-enter')
		root.innerHTML = `
			${f.source ? `<p class="fig-source">${f.source}</p>` : ''}
			<h2 class="fig-title">${f.title}</h2>
			<div class="fig-card">
				<div class="fig-stage"><svg role="img"></svg><div class="fig-marks" aria-hidden="true"></div>${f.meter ? '<b class="fig-meter" aria-hidden="true"></b>' : ''}</div>
				<p class="fig-caption" aria-live="polite"></p>
				<div class="fig-try" hidden></div>
			</div>
			<div class="fig-below">
				<p class="fig-prompt">${f.prompt}</p>
				<div class="fig-choices" role="radiogroup" aria-label="Your answer">${f.choices
					// The label sits in one span, so a subscript stays in its word instead of becoming its own flex item.
					.map((c, i) => `<button class="fig-choice" role="radio" aria-checked="false" data-i="${i}"><span>${c}</span></button>`)
					.join('')}</div>
				<div class="fig-reveal" hidden></div>
				<div class="fig-actions"></div>
			</div>`
		const $ = (s) => root.querySelector(s)
		const svg = $('svg'), caption = $('.fig-caption'), reveal = $('.fig-reveal'), actions = $('.fig-actions'), tryBox = $('.fig-try')
		const S = { phase: 'ask', pick: -1, tried: -1, t: f.ask.t, k: 0, hold: 0, holdIdx: 0, last: 0, said: '', visible: true, frame: 0, tween: null, z: 1, width: 0 }
		const open = () => S.phase === 'ask' || S.phase === 'retry'
		let sayTimer = 0

		// The caption crossfades to new words. After a quiet stretch, with nothing on it, the words ease in.
		function say(text) {
			if (text === S.said) return
			S.said = text
			clearTimeout(sayTimer)
			if (reduce || !caption.textContent) {
				caption.textContent = text
				return void (text && !reduce && enter(caption))
			}
			caption.classList.add('fig-out')
			sayTimer = setTimeout(() => {
				caption.textContent = text
				caption.classList.remove('fig-out')
			}, 120)
		}

		// As the pane is widened, what is above the place being read grows and would push it out of sight. So the
		// panel remembers where that place stands, and puts it back there after each change of width: what was last
		// brought into view, such as the verdict, or once that's scrolled away, the first block in sight.
		const TOP = 60 // under the title bar's buttons
		let brought = null, reading = null
		function note() {
			const seen = (el) => {
				const r = el.getBoundingClientRect()
				return r.height > 0 && r.bottom > TOP && r.top < innerHeight
			}
			const el = brought?.isConnected && seen(brought) ? brought : scrollY > 0 ? [...root.querySelectorAll('.fig-title, .fig-card, .fig-prompt, .fig-choices, .fig-why, .fig-book, .fig-actions')].find(seen) : null
			reading = el && { el, y: el.getBoundingClientRect().top }
		}
		function hold() {
			if (!reading?.el.isConnected) return
			const { el, y } = reading
			scrollBy({ top: el.getBoundingClientRect().top - y, behavior: 'instant' })
			if (el === brought) el.scrollIntoView({ block: 'nearest', behavior: 'instant' })
			note()
		}

		function paint() {
			// The panel's size first, since the drawing's width depends on the space around it.
			const width = root.offsetWidth, z = scaleAt(width), resized = width !== S.width
			S.width = width
			if (z !== S.z) root.style.setProperty('--u', `${(S.z = z)}px`)
			const w = svg.getBoundingClientRect().width
			if (!w) return
			// Below its design width the drawing scales down as a whole instead of rearranging. Above it, the drawing
			// grows with the words around it, and only the room beyond that goes to spreading it out.
			const dw = Math.max(w / z, f.width || 0), k = w / dw
			const { h, svg: body } = f.draw(dw, S.t, S.phase)
			svg.setAttribute('viewBox', `0 0 ${dw} ${h}`)
			svg.setAttribute('height', h * k)
			if (resized) hold()
			svg.setAttribute('aria-label', `${f.title}. ${S.said}`)
			svg.innerHTML = DisceParts.defs() + body
			const items = []
			// The meter is the figure's one live number, such as its clock. It sits in an empty part of the drawing.
			if (f.meter) {
				const m = $('.fig-meter'), at = f.meterAt(dw)
				// As Apple shows a reading, such as a distance in Fitness: the number large, its unit small beside it.
				const v = String(f.meter(S.t, S.phase, S.phase === 'run' && !S.hold)), [, num, unit] = v.match(/^([−+-]?[\d.,:]+)(\s*\S.*)?$/) || []
				if (num) m.replaceChildren(num, Object.assign(document.createElement('span'), { className: 'fig-unit', textContent: unit || '' }))
				else m.textContent = v
				items.push({ el: m, key: '\u0000meter', x: at.x * k, y: at.y * k, ax: 0.5, ay: 0.5 })
			}
			// Marks are the few names that belong beside a part, such as "First booth": text outside the drawing,
			// placed at (x, y) in the drawing's units with its middle (or start or end) on x. Its middle sits on y, or
			// its bottom with v: 'above' or its top with v: 'below'. The text keeps its size when the drawing scales
			// down, so anchor it on the side away from the drawing. A mark whose part comes and goes fades with it (a).
			if (f.marks) {
				const marks = f.marks(dw, S.t, S.phase).filter((m) => (m.a ?? 1) > 0)
				const box = $('.fig-marks')
				box.innerHTML = marks.map((m) => `<span style="opacity:${m.a ?? 1}">${m.text}</span>`).join('')
				marks.forEach((m, i) =>
					items.push({ el: box.children[i], key: m.text, x: m.x * k, y: m.y * k, ax: { start: 0, middle: 0.5, end: 1 }[m.align || 'middle'], ay: { above: 1, below: 0 }[m.v] ?? 0.5 }),
				)
			}
			return settle(items, w, h * k, k, z)
		}

		// The meter and the marks are text laid over the drawing at the points the figure gives, worked out from its
		// numbers by a model that can't see it. Where a spot covers a value, a part, a line or another name, or runs off
		// the stage, the text moves to the nearest clear spot around the same point, first away from its part. It keeps
		// a spot it moved to while that stays clear, so a name beside a moving part doesn't flick between two places.
		const spots = new Map()
		const STEPS = [4, 8, 12, 18, 26, 36, 48, 64]
		// What each point of a line under the text costs, against a part's covered area in square pixels: a line run
		// through a name costs about what half the name on a part does.
		const LINE = 30
		function settle(items, W, H, k, z) {
			const o = svg.getBoundingClientRect()
			const solids = solidsIn(svg, o, W, H), lines = linesIn(svg, o, W, H, z)
			// Every size is read before anything moves, so the page lays out once.
			const sized = items.map((it) => ({ ...it, w: it.el.offsetWidth, h: it.el.offsetHeight }))
			const taken = solids.slice(), placed = []
			for (const it of sized) {
				const base = { x: it.x - it.ax * it.w, y: it.y - it.ay * it.h, w: it.w, h: it.h }
				const away = it.ay === 1 ? [0, -1] : it.ay === 0 ? [0, 1] : it.ax === 0 ? [1, 0] : it.ax === 1 ? [-1, 0] : [0, -1]
				const dirs = [away, [0, -1], [0, 1], [-1, 0], [1, 0], [-0.7, -0.7], [0.7, -0.7], [-0.7, 0.7], [0.7, 0.7]]
				const at = (d) => ({ ...base, x: base.x + d[0], y: base.y + d[1] })
				const inside = (r) => r.x >= 0 && r.x + r.w <= W && r.y >= -8 && r.y + r.h <= H + 8
				// Only the points within reach of the furthest spot tried, and inside the text's ink, not its line gap.
				const near = lines.filter((p) => Math.abs(p.x - base.x - base.w / 2) < base.w / 2 + 70 * z && Math.abs(p.y - base.y - base.h / 2) < base.h / 2 + 70 * z)
				const crossed = (r) => near.reduce((a, p) => a + (p.x > r.x + 1 && p.x < r.x + r.w - 1 && p.y > r.y + 2 && p.y < r.y + r.h - 2), 0)
				const cover = (r) => taken.reduce((a, s) => a + overlap(r, s), 0) + LINE * z * z * crossed(r) + (inside(r) ? 0 : 1e6)
				const last = spots.get(it.key)
				let shift = [0, 0], best = cover(base)
				if (best > 0 && last && cover(at(last)) === 0) (shift = last), (best = 0)
				for (const step of STEPS) {
					if (best === 0) break
					const d = step * z
					for (const [dx, dy] of dirs) {
						const c = cover(at([dx * d, dy * d]))
						if (c < best) (best = c), (shift = [dx * d, dy * d])
						if (c === 0) break
					}
				}
				spots.set(it.key, shift)
				const r = at(shift)
				taken.push(r)
				placed.push({ text: it.el.textContent, ...r, crowded: best > 0, lined: crossed(r) })
				Object.assign(it.el.style, { left: `${r.x}px`, top: `${r.y}px` })
			}
			return { W, H, k, solids, placed }
		}

		function setActions() {
			if (open()) actions.innerHTML = `<button class="fig-btn primary" data-act="check" ${S.pick < 0 ? 'disabled' : ''}>Check</button>`
			else if (S.phase === 'run' && stepped)
				actions.innerHTML = `<button class="fig-btn" data-act="back" ${S.k <= 1 ? 'disabled' : ''}>Back</button><span class="fig-count">${S.k} of ${n}</span><button class="fig-btn primary" data-act="next">${S.k < n ? 'Next' : 'See the answer'}</button>`
			else if (S.phase === 'run') actions.innerHTML = ''
			else actions.innerHTML = `<button class="fig-btn quiet" data-act="again">${stepped ? 'Step through again' : 'Run it again'}</button><button class="fig-btn primary" data-act="continue">Continue</button>`
		}

		// While the question is open, every choice shows, and the one already tried is greyed out. Once it's settled,
		// the other choices go: the one you picked stays as the reminder of what you said.
		function setChoices() {
			root.querySelectorAll('.fig-choice').forEach((b, i) => {
				b.setAttribute('aria-checked', String(i === S.pick))
				b.disabled = !open() || i === S.tried
				b.classList.toggle('fig-tried', open() && i === S.tried)
				b.hidden = !open() && i !== S.pick
			})
		}

		// A wrong first answer gets its hint and one more pick, before anything runs: a hint and a second try teach
		// more than being handed the answer. Only one more, since with three choices a third would be forced.
		function check() {
			// Each answer goes out to whoever hosts the figure, so Disce can keep it with the rest of his answers.
			root.dispatchEvent(new CustomEvent('figure:answered', { bubbles: true, detail: { first: S.phase === 'ask', right: S.pick === f.right } }))
			if (S.phase === 'ask' && S.pick !== f.right && f.hint?.[S.pick]) {
				S.phase = 'retry'
				S.tried = S.pick
				S.pick = -1
				reveal.innerHTML = `<p class="fig-why">${SYM.hint}<b>Not quite.</b> ${f.hint[S.tried]}</p>`
				reveal.hidden = false
				enter(reveal)
				setChoices()
				setActions()
				return bring(actions)
			}
			run()
		}

		// In a pane narrower than the figure is tall, what just changed can be out of sight: the hint and its Check
		// below the fold, or the drawing scrolled away when the run starts. Scroll only as far as it takes.
		const bring = (el) => {
			brought = el
			el.scrollIntoView({ block: 'nearest', behavior: reduce ? 'auto' : 'smooth' })
			note()
		}
		const enter = (el) => {
			el.classList.remove('fig-enter')
			void el.offsetWidth
			el.classList.add('fig-enter')
		}
		const fill = (input) => input.style.setProperty('--p', `${((input.value - input.min) / (input.max - input.min)) * 100}%`)

		function showReveal() {
			const right = S.pick === f.right
			reveal.innerHTML = `
				<p class="fig-why">${right ? SYM.right : SYM.hint}<b>${right ? 'Right.' : 'Not quite.'}</b> ${f.why[S.pick]} ${f.lesson}</p>
				<figure class="fig-book"><blockquote>“${f.quote}”</blockquote><a class="fig-page" href="#page-${f.page ?? ''}">${f.page != null ? `Page ${f.page}` : 'In the book'}</a></figure>`
			reveal.hidden = false
			enter(reveal)
			// The one value to change sits under the drawing it changes and the sentence that describes it.
			const tr = f.try
			if (tr) {
				tryBox.innerHTML = `<label for="fig-try">${tr.label}</label><output for="fig-try">${tr.out(tr.value)}</output><input id="fig-try" type="range" min="${tr.min}" max="${tr.max}" step="${tr.step}" value="${tr.value}">`
				tryBox.hidden = false
				enter(tryBox)
				fill(tryBox.querySelector('input'))
			}
			// Once the slider is in, since it sits above the verdict and pushes it down.
			bring(reveal.firstElementChild)
		}

		// Each run replays the question's own case, so the verdict below it stays true; the slider explores after it.
		const tryStart = f.try?.value
		function run() {
			if (f.try) f.try.value = tryStart
			f.onRun?.()
			// The run starts from the beginning: when the stage showed a later moment, it cuts back with a fade.
			if (S.t !== 0 && !reduce) {
				svg.classList.remove('fig-cut')
				void svg.getBoundingClientRect()
				svg.classList.add('fig-cut')
			}
			Object.assign(S, { phase: 'run', t: 0, k: 0, hold: 0, holdIdx: 0, last: 0, tween: null })
			reveal.hidden = true
			tryBox.hidden = true
			setChoices()
			bring($('.fig-stage'))
			if (stepped) return go(1)
			setActions()
			say(f.runSay)
			if (reduce) return finish()
			paint()
			schedule()
		}

		// Stepped figures: move to step k, easing model time from where it is.
		function go(k) {
			if (k < 1) return
			if (k > n) return finish()
			S.k = k
			S.tween = reduce ? null : { from: S.t, to: k, start: 0, ms: f.steps[k - 1].ms || f.stepMs || 700 }
			if (reduce) S.t = k
			say(f.steps[k - 1].say)
			setActions()
			paint()
			schedule()
		}

		function finish() {
			S.phase = 'done'
			S.tween = null
			S.t = f.doneT()
			say(f.doneSay())
			setChoices()
			setActions()
			showReveal()
			paint()
		}

		function frame(now) {
			S.frame = 0
			if (S.phase !== 'run') return
			if (S.tween) {
				const tw = S.tween
				tw.start ||= now
				const x = Math.min(1, (now - tw.start) / tw.ms)
				S.t = tw.from + (tw.to - tw.from) * ease(x)
				if (x >= 1) S.tween = null
				paint()
				return S.tween && schedule()
			}
			if (stepped) return
			const dt = S.last ? Math.min(0.1, (now - S.last) / 1000) : 0
			S.last = now
			if (S.hold && now < S.hold) return schedule()
			if (S.hold) {
				S.hold = 0
				// A held caption tells what is true at that moment, such as how full the tub is. Once the model moves
				// on it would be telling a moment that's gone, beside a meter that has moved past it, so it goes. The
				// drawing and the meter carry the run until the next moment or the end.
				say('')
				paint()
			}
			let t = S.t + dt * f.speed
			const h = f.holds[S.holdIdx]
			// Stop on each moment long enough to read what it says.
			if (h && t >= h.at) {
				t = h.at
				S.hold = now + h.ms
				S.holdIdx++
				say(h.say)
			}
			S.t = Math.min(t, f.t1())
			paint()
			if (S.t >= f.t1() && !S.hold) return finish()
			schedule()
		}
		const schedule = () => {
			if (S.visible && !S.frame) S.frame = requestAnimationFrame(frame)
		}

		root.addEventListener('click', (e) => {
			const b = e.target.closest('button')
			if (!b || b.disabled) return
			if (b.dataset.i != null && open()) {
				S.pick = +b.dataset.i
				setChoices()
				setActions()
			} else if (b.dataset.act === 'check') check()
			else if (b.dataset.act === 'again') run()
			else if (b.dataset.act === 'next') go(S.k + 1)
			else if (b.dataset.act === 'back') go(S.k - 1)
			else if (b.dataset.act === 'continue') root.dispatchEvent(new CustomEvent('figure:continue', { bubbles: true }))
		})
		root.addEventListener('keydown', (e) => {
			if (!stepped || S.phase !== 'run' || e.target.closest('input, textarea')) return
			if (e.key === 'ArrowRight') go(S.k + 1)
			else if (e.key === 'ArrowLeft') go(S.k - 1)
			else return
			e.preventDefault()
		})
		root.addEventListener('input', (e) => {
			if (e.target.id !== 'fig-try') return
			f.try.value = +e.target.value
			f.try.set?.(f.try.value)
			fill(e.target)
			tryBox.querySelector('output').textContent = f.try.out(f.try.value)
			S.t = f.doneT()
			say(f.doneSay())
			paint()
		})
		new ResizeObserver(paint).observe(svg)
		addEventListener('scroll', note, { passive: true })
		new IntersectionObserver(([e]) => {
			S.visible = e.isIntersecting
			if (S.visible) {
				S.last = 0
				schedule()
			}
		}).observe(root)

		say(f.ask.say)
		setChoices()
		setActions()
		paint()
		// For a check: draws any moment at once and says what then sits on the stage.
		return {
			show(t, phase) {
				Object.assign(S, { t, phase })
				return paint()
			},
		}
	}

	window.DisceFigure = { mount, overlap }
})()
