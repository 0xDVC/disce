// Disce figure kit: the check every figure passes before anyone sees it. DisceCheck(script) runs a figure's script,
// the body of a function of the parts library P, through every phase the runtime will, and returns what is wrong
// with it as sentences the figure's writer can act on. An empty list passes. It needs parts.js, figure.js and
// figure.css on the page, since it lays the figure out the way the pane does to see what covers what.
;(() => {
	// Words a reader takes in at each place, at most. A figure that needs more is explaining in words what the
	// drawing should show.
	const WORDS = { title: 5, caption: 16, prompt: 22, choice: 7, hint: 24, why: 26, lesson: 24, step: 22, hold: 18, label: 5, mark: 3, value: 4 }
	const strip = (s) => String(s).replace(/<[^>]*>/g, '').replace(/&[a-z#0-9]+;/gi, ' ')
	const count = (s) => strip(s).split(/\s+/).filter(Boolean).length
	const quote = (s) => `“${strip(s).replace(/\s+/g, ' ').trim().slice(0, 40)}”`
	// The pane's narrowest and widest, in points. Names keep their size as the drawing scales down to fit.
	const PANES = [380, 760]
	// The smallest text in the drawing may stand in the narrow pane, in points: a value on a chip or tile at the size
	// of the panel's small text, and an axis name a little smaller, since it's read once.
	const MIN_VALUE = 12, MIN_NAME = 9

	function check(script) {
		const out = []
		const bad = (s) => typeof s !== 'string' || /NaN|undefined|Infinity|\[object/.test(s)
		const make = () => new Function('P', script)(DisceParts)
		let f
		try {
			f = make()
		} catch (e) {
			return [`The script throws: ${e}`]
		}
		if (!f || typeof f !== 'object') return ['The script returns no figure object.']
		const fn = (k) => typeof f[k] === 'function'
		for (const k of ['title', 'prompt', 'lesson']) if (typeof f[k] !== 'string' || !f[k].trim()) out.push(`${k} is missing.`)
		if (!(f.width > 0)) out.push('width is missing.')
		if (!f.ask || typeof f.ask.t !== 'number' || typeof f.ask.say !== 'string') out.push('ask needs t and say.')
		const n = Array.isArray(f.choices) ? f.choices.length : 0
		if (n !== 3 || !f.choices.every((c) => typeof c === 'string' && c.trim())) out.push('choices must be three answers.')
		if (!(Number.isInteger(f.right) && f.right >= 0 && f.right < n)) out.push('right must be the index of a choice.')
		if (!Array.isArray(f.hint) || f.hint.length !== n || f.hint.some((h, i) => (i === f.right) !== (h == null) || (h != null && typeof h !== 'string')))
			out.push('hint needs a question for each wrong choice and null at the right one.')
		if (!Array.isArray(f.why) || f.why.length !== n || f.why.some((w) => typeof w !== 'string' || !w.trim())) out.push('why needs an explanation for each choice.')
		for (const k of ['draw', 'doneT', 'doneSay']) if (!fn(k)) out.push(`${k} is missing.`)
		const tr = f.try
		if (!tr || typeof tr.label !== 'string' || !(tr.max > tr.min) || !(tr.step > 0) || typeof tr.value !== 'number' || typeof tr.out !== 'function')
			out.push('try needs label, min, max, step, value and out.')
		const stepped = Array.isArray(f.steps)
		if (stepped) {
			if (f.steps.length < 2 || f.steps.length > 8 || f.steps.some((s) => typeof s?.say !== 'string')) out.push('steps must be 2 to 8 steps, each with say.')
		} else if (!fn('t1') || typeof f.runSay !== 'string' || !(f.speed > 0) || !Array.isArray(f.holds)) {
			out.push('A timed figure needs runSay, speed, holds and t1; a stepped one needs steps.')
		}
		if (out.length) return out

		// Every moment the reader can see: the question, the run, and the end with the slider at both ends and between.
		const moments = []
		const parser = new DOMParser()
		const runs = new Set()
		const words = (s, at, most) => {
			if (bad(s)) out.push(`The words at ${at} have NaN or undefined in them, or aren't words.`)
			else if (most && count(s) > most) out.push(`${at[0].toUpperCase()}${at.slice(1)} is ${count(s)} words: say it in ${most} or fewer.`)
		}
		const draw = (w, t, phase, at) => {
			let d
			try {
				d = f.draw(w, t, phase)
			} catch (e) {
				return out.push(`draw throws at ${at}: ${e}`)
			}
			if (!d || !(d.h > 0) || typeof d.svg !== 'string') return out.push(`draw returns no { h, svg } at ${at}.`)
			if (bad(d.svg)) return out.push(`draw writes NaN, undefined or Infinity at ${at}.`)
			const doc = parser.parseFromString(`<svg xmlns="http://www.w3.org/2000/svg">${DisceParts.defs()}${d.svg.replaceAll('&nbsp;', '&#160;')}</svg>`, 'image/svg+xml')
			if (doc.querySelector('parsererror')) return out.push(`draw's SVG doesn't parse at ${at}.`)
			if (phase === 'run') runs.add(d.svg)
			if (fn('meter')) words(f.meter(t, phase, phase === 'run'), `the meter at ${at}`, WORDS.value)
			if (fn('marks')) {
				const m = f.marks(w, t, phase)
				if (!Array.isArray(m) || m.some((k) => !isFinite(k.x) || !isFinite(k.y) || typeof k.text !== 'string')) out.push(`marks at ${at} need x, y and text.`)
				else {
					const shown = m.filter((k) => (k.a ?? 1) > 0)
					if (shown.length > 3) out.push(`${shown.length} marks show at ${at}: name at most three parts.`)
					for (const k of shown) words(k.text, `the mark ${quote(k.text)}`, WORDS.mark)
				}
			}
		}
		try {
			const start = tr.value
			f.onRun?.()
			words(f.title, 'the title', WORDS.title)
			words(f.ask.say, 'the caption under the question’s drawing', WORDS.caption)
			words(f.prompt, 'the question', WORDS.prompt)
			f.choices.forEach((c) => words(c, `the choice ${quote(c)}`, WORDS.choice))
			f.hint.forEach((h) => h && words(h, `the hint ${quote(h)}`, WORDS.hint))
			f.why.forEach((w) => words(w, `the explanation ${quote(w)}`, WORDS.why))
			words(f.lesson, 'the lesson', WORDS.lesson)
			words(tr.label, 'the slider’s label', WORDS.label)
			// The widest pane's card is 443 of the drawing's units across, since the drawing grows with the pane.
			const widths = [f.width, Math.max(f.width, 443)]
			for (const w of widths) draw(w, f.ask.t, 'ask', `the question, ${w} wide`)
			const tall = f.draw(f.width, f.ask.t, 'ask')?.h
			if (tall < 160) out.push(`The drawing is ${Math.round(tall)} tall at the question, ${f.width} wide: make it at least 160, with the parts the question is about big enough to read at a glance.`)
			moments.push([f.ask.t, 'ask', 'the question', () => {}])
			if (stepped) {
				for (let k = 0; k <= f.steps.length; k += 0.5) draw(f.width, k, 'run', `step ${k}`)
				f.steps.forEach((s, i) => words(s.say, `the caption at step ${i + 1}`, WORDS.step))
				for (let k = 1; k <= f.steps.length; k++) moments.push([k, 'run', `step ${k}`, () => {}])
			} else {
				const end = f.t1()
				if (!(end > 0) || !isFinite(end)) out.push('t1() must be a time after 0.')
				else
					for (let i = 0; i <= 12; i++) {
						draw(f.width, (end * i) / 12, 'run', `t = ${(end * i) / 12}`)
						if (i % 3 === 0) moments.push([(end * i) / 12, 'run', `t = ${+((end * i) / 12).toFixed(2)} in the run`, () => {}])
					}
				words(f.runSay, 'the caption as the run starts', WORDS.hold)
				for (const h of f.holds) words(h.say, `the caption held at ${+h.at.toFixed(2)}`, WORDS.hold)
			}
			const mid = tr.min + Math.round((tr.max - tr.min) / 2 / tr.step) * tr.step
			for (const v of [tr.min, mid, tr.max]) {
				tr.value = v
				tr.set?.(v)
				words(tr.out(v), `the slider at ${v}`, WORDS.value)
				const t = f.doneT()
				if (!isFinite(t)) {
					out.push(`doneT() isn't a time with the slider at ${v}.`)
					continue
				}
				for (const w of widths) draw(w, t, 'done', `the end with the slider at ${v}, ${w} wide`)
				words(f.doneSay(), `the caption at the end with the slider at ${v}`, WORDS.step)
				moments.push([t, 'done', `the end with the slider at ${v}`, (g) => (g.try.value = v, g.try.set?.(v))])
			}
			tr.value = start
			if (runs.size < 2) out.push('The drawing never changes during the run.')
		} catch (e) {
			out.push(`The figure throws: ${e}`)
		}
		if (out.length) return out.slice(0, 6)
		return layout(make, moments).slice(0, 6)
	}

	// Lays the figure out in the pane at its narrowest and widest, at every moment, and lists what covers what: two
	// values in the drawing on top of each other, a name or the meter on a value or on each other where the runtime
	// found no clear spot for it, and a value hanging off the stage. Places are in the drawing's own units.
	function layout(make, moments) {
		const out = [], said = new Set()
		const at = (r, k) => `x ${Math.round(r.x / k)}–${Math.round((r.x + r.w) / k)}, y ${Math.round(r.y / k)}–${Math.round((r.y + r.h) / k)}`
		const tell = (s) => said.has(s) || (said.add(s), out.push(s))
		for (const width of PANES) {
			const root = document.createElement('article')
			root.style.width = `${width}px`
			document.body.append(root)
			const g = make()
			const fig = DisceFigure.mount(root, g)
			for (const [t, phase, when, set] of moments) {
				set(g)
				const r = fig.show(t, phase)
				if (!r) continue
				const { W, H, k, solids, placed } = r
				const values = solids.filter((s) => s.text)
				const where = `${when} in a ${width}-point pane`
				// The same value drawn twice on one spot is one value fading between tones, not two in a heap.
				const twin = (a, b) => a.text === b.text && DisceFigure.overlap(a, b) >= 0.8 * Math.min(a.w * a.h, b.w * b.h)
				values.forEach((a, i) => {
					for (const b of values.slice(i + 1))
						if (DisceFigure.overlap(a, b) && !twin(a, b)) tell(`${quote(a.text)} (${at(a, k)}) covers ${quote(b.text)} (${at(b, k)}) at ${where}.`)
					if (a.x < -1 || a.x + a.w > W + 1 || a.y < -9 || a.y + a.h > H + 9) tell(`${quote(a.text)} (${at(a, k)}) runs off the drawing, which is ${Math.round(W / k)} by ${Math.round(H / k)}, at ${where}.`)
				})
				// A value the reader studies, at the question or the end, has to be big enough to read in the narrow
				// pane. (Mid-run, a value may be turning over or easing in.)
				const small = width === PANES[0] && phase !== 'run' && values.find((v) => v.h < (v.bare ? MIN_NAME : MIN_VALUE))
				if (small?.bare) tell(`${quote(small.text)} is ${Math.round(small.h)} points tall at ${where}, too small to read: set text in the drawing larger, or make the figure narrower.`)
				else if (small) tell(`${quote(small.text)} is ${Math.round(small.h)} points tall at ${where}, too small to read: draw the values, and the chips or tiles that carry them, at least ${Math.ceil(MIN_VALUE / k)} units tall, or make the figure narrower.`)
				// A name the runtime could only leave on a part is a crowded drawing, not a broken one; on a value, on
				// another name or off the stage, it can't be read.
				placed.forEach((p, i) => {
					if (!p.crowded) return
					const hit = [...values, ...placed.slice(0, i)].find((s) => DisceFigure.overlap(p, s))
					const off = p.x < 0 || p.x + p.w > W || p.y < -8 || p.y + p.h > H + 8
					if (hit || off) tell(`There's no clear spot for ${quote(p.text)} near ${at(p, k)}: it ${hit ? `covers ${quote(hit.text)}` : 'runs off the drawing'} at ${where}. Leave room around the point it names.`)
					// A line through a few points of a name can be read past; one run through its letters can't.
					else if (p.lined >= 4) tell(`${quote(p.text)} sits on a line of the drawing near ${at(p, k)} at ${where}, with no clear spot within reach. Put it where no curve, axis or cable runs, beside the part it names.`)
				})
			}
			root.remove()
		}
		return out
	}

	window.DisceCheck = check
})()
