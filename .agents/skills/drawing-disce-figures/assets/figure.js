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

	function mount(root, f) {
		const stepped = Array.isArray(f.steps)
		const n = stepped ? f.steps.length : 0
		root.classList.add('fig')
		root.innerHTML = `
			<p class="fig-source">${f.source}</p>
			<h2 class="fig-title">${f.title}</h2>
			<div class="fig-stage"><svg role="img"></svg><div class="fig-marks" aria-hidden="true"></div>${f.meter ? '<b class="fig-meter" aria-hidden="true"></b>' : ''}</div>
			<p class="fig-caption" aria-live="polite"></p>
			<div class="fig-try" hidden></div>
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
		const S = { phase: 'ask', pick: -1, tried: -1, t: f.ask.t, k: 0, hold: 0, holdIdx: 0, last: 0, said: '', visible: true, frame: 0, tween: null }
		const open = () => S.phase === 'ask' || S.phase === 'retry'
		let sayTimer = 0

		function say(text) {
			if (text === S.said) return
			S.said = text
			clearTimeout(sayTimer)
			if (reduce || !caption.textContent) return void (caption.textContent = text)
			caption.classList.add('fig-out')
			sayTimer = setTimeout(() => {
				caption.textContent = text
				caption.classList.remove('fig-out')
			}, 120)
		}

		function paint() {
			const w = svg.getBoundingClientRect().width
			if (!w) return
			// Below its design width the drawing scales down as a whole instead of rearranging.
			const dw = Math.max(w, f.width || 0), k = w / dw
			const { h, svg: body } = f.draw(dw, S.t, S.phase)
			svg.setAttribute('viewBox', `0 0 ${dw} ${h}`)
			svg.setAttribute('height', h * k)
			svg.setAttribute('aria-label', `${f.title}. ${S.said}`)
			svg.innerHTML = DisceParts.defs() + body
			// The meter is the figure's one live number, such as its clock. It sits in an empty part of the drawing.
			if (f.meter) {
				const m = $('.fig-meter'), at = f.meterAt(dw)
				m.textContent = f.meter(S.t, S.phase, S.phase === 'run' && !S.hold)
				Object.assign(m.style, { left: `${at.x * k}px`, top: `${at.y * k}px` })
			}
			// Marks are the few names that belong beside a part, such as "First booth": text outside the drawing,
			// placed at (x, y) in the drawing's units with its middle (or start or end) on x. Its middle sits on y, or
			// its bottom with v: 'above' or its top with v: 'below'. The text keeps its size when the drawing scales
			// down, so anchor it on the side away from the drawing. A mark whose part comes and goes fades with it (a).
			if (f.marks)
				$('.fig-marks').innerHTML = f
					.marks(dw, S.t, S.phase)
					.filter((m) => (m.a ?? 1) > 0)
					.map((m) => `<span style="left:${m.x * k}px;top:${m.y * k}px;opacity:${m.a ?? 1};transform:translate(${{ start: 0, middle: -50, end: -100 }[m.align || 'middle']}%, ${{ above: -100, below: 0 }[m.v] ?? -50}%)">${m.text}</span>`)
					.join('')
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
			if (S.phase === 'ask' && S.pick !== f.right && f.hint?.[S.pick]) {
				S.phase = 'retry'
				S.tried = S.pick
				S.pick = -1
				reveal.innerHTML = `<p class="fig-why"><b>Not quite.</b> ${f.hint[S.tried]}</p>`
				reveal.hidden = false
				enter(reveal)
				setChoices()
				return setActions()
			}
			run()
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
				<p class="fig-why"><b>${right ? 'Right.' : 'Not quite.'}</b> ${f.why[S.pick]} ${f.lesson}</p>
				<figure class="fig-book"><blockquote>“${f.quote}”</blockquote><a class="fig-page" href="#page-${f.page}" data-page="${f.page}">Page ${f.page}</a></figure>`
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
	}

	window.DisceFigure = { mount }
})()
