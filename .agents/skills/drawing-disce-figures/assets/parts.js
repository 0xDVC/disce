// Disce figure kit: parts that read as objects. Each function returns SVG markup as a string.
// The view is a front elevation seen from a little above: a solid shows its front face and, above it, a strip
// of its top. (x, y) is where the part stands on the ground, so y grows toward the viewer: a part with a larger y
// stands nearer and is drawn later. Every fill is a theme token from figure.css, so the drawing follows the theme.
// tone: 'struct' for the setting (light grey), 'body' for the subject (darker), 'lit' for the one part to watch.
;(() => {
	const TONES = {
		struct: { top: 'var(--top)', face: 'var(--face)', side: 'var(--side)', edge: 'var(--edge)' },
		body: { top: 'var(--body-top)', face: 'var(--body)', side: 'var(--body-side)', edge: 'var(--body-side)' },
		lit: { top: 'var(--lit-top)', face: 'var(--lit)', side: 'var(--lit-side)', edge: 'var(--lit-edge)' },
	}
	const tone = (t) => TONES[t] || TONES.struct
	const r2 = (n) => Math.round(n * 100) / 100
	const LINE = 0.75

	// Shared <defs>: put once at the start of the drawing.
	const defs = () =>
		`<defs><filter id="fig-soft" x="-20%" y="-200%" width="140%" height="500%"><feGaussianBlur stdDeviation="1.6"/></filter>` +
		`<filter id="fig-drop" x="-30%" y="-30%" width="160%" height="170%"><feDropShadow dx="0.7" dy="1.5" stdDeviation="1.1" style="flood-color:var(--halo)"/></filter></defs>`

	// A soft shadow under a part that stands on the ground at y.
	const halo = (cx, y, rx, ry = 1.6) =>
		`<ellipse cx="${r2(cx)}" cy="${r2(y + 0.4)}" rx="${r2(rx)}" ry="${r2(ry)}" fill="var(--halo)" filter="url(#fig-soft)"/>`

	// A box: front face w × h standing at (x, y) with its left edge at x, and a top strip of depth d above it.
	function box(x, y, w, h, d, t = 'struct', r = 1) {
		const c = tone(t)
		const top = y - h - d
		return `<g stroke-width="${LINE}" stroke-linejoin="round">` +
			`<rect x="${r2(x)}" y="${r2(top)}" width="${r2(w)}" height="${r2(d + r)}" rx="${r}" fill="${c.top}" stroke="${c.edge}"/>` +
			`<rect x="${r2(x)}" y="${r2(y - h)}" width="${r2(w)}" height="${r2(h)}" rx="${r}" fill="${c.face}" stroke="${c.edge}"/>` +
			`</g>`
	}

	// A cylinder standing at (cx, y): radius rx, height h. Its top is an ellipse; its side is shaded round.
	let gradients = 0
	function cylinder(cx, y, rx, h, t = 'struct') {
		const c = tone(t)
		const ry = rx * 0.3
		const id = `fig-round-${++gradients}`
		return `<linearGradient id="${id}"><stop offset="0" style="stop-color:${c.face}"/><stop offset="0.35" style="stop-color:${c.top}"/><stop offset="1" style="stop-color:${c.side}"/></linearGradient>` +
			`<g stroke="${c.edge}" stroke-width="${LINE}">` +
			`<path d="M${r2(cx - rx)} ${r2(y - h)}V${r2(y)}A${r2(rx)} ${r2(ry)} 0 0 0 ${r2(cx + rx)} ${r2(y)}V${r2(y - h)}" fill="url(#${id})"/>` +
			`<ellipse cx="${r2(cx)}" cy="${r2(y - h)}" rx="${r2(rx)}" ry="${r2(ry)}" fill="${c.top}"/>` +
			`</g>`
	}

	// A laptop at (cx, y), open and facing the viewer, drawn as a MacBook: a thin dark bezel round the screen, and the
	// base seen from a little above, its deck widening toward the viewer, with a keyboard well and a front edge.
	function laptop(cx, y, t = 'struct') {
		const c = tone(t)
		const X = (dx) => r2(cx + dx), Y = (dy) => r2(y + dy)
		let s = halo(cx, y, 17, 1.4)
		s += `<rect x="${X(-14)}" y="${Y(-30.5)}" width="28" height="20" rx="2.4" fill="var(--deep)"/>`
		s += `<rect x="${X(-12.6)}" y="${Y(-29.1)}" width="25.2" height="16.8" rx="1.1" fill="var(--glass)"/>`
		s += `<path d="M${X(-14.2)} ${Y(-10.5)}H${X(14.2)}L${X(16.5)} ${Y(-1.8)}H${X(-16.5)}Z" fill="${c.top}" stroke="${c.top}" stroke-width="0.8" stroke-linejoin="round"/>`
		s += `<path d="M${X(-11.6)} ${Y(-9.4)}H${X(11.6)}L${X(12.4)} ${Y(-6.2)}H${X(-12.4)}Z" fill="${c.face}"/>`
		s += `<rect x="${X(-4)}" y="${Y(-5.2)}" width="8" height="2.4" rx="0.6" fill="${c.face}" opacity="0.6"/>`
		s += `<rect x="${X(-16.6)}" y="${Y(-2)}" width="33.2" height="2" rx="1" fill="${c.side}"/>`
		return s
	}

	// A router as the book draws it: a puck with arrows crossing on its top.
	function router(cx, y, t = 'struct') {
		const c = tone(t)
		const rx = 15, ry = rx * 0.3, h = 8, top = y - h
		let s = halo(cx, y + ry - 1, rx + 2, 1.8) + cylinder(cx, y, rx, h, t)
		const arrow = (dx, dy, out) => {
			const [x1, y1, x2, y2] = out ? [cx + dx * 0.25, top + dy * 0.25, cx + dx, top + dy] : [cx + dx, top + dy, cx + dx * 0.25, top + dy * 0.25]
			const a = Math.atan2(y2 - y1, x2 - x1), k = 1.8
			return `<path d="M${r2(x1)} ${r2(y1)}L${r2(x2)} ${r2(y2)}M${r2(x2 - k * Math.cos(a - 0.6))} ${r2(y2 - k * Math.sin(a - 0.6))}L${r2(x2)} ${r2(y2)}L${r2(x2 - k * Math.cos(a + 0.6))} ${r2(y2 - k * Math.sin(a + 0.6))}" fill="none" stroke="${c.edge}" stroke-width="0.8" stroke-linecap="round" stroke-linejoin="round"/>`
		}
		s += arrow(-10, -2.6, false) + arrow(10, 2.6, false) + arrow(-10, 2.6, true) + arrow(10, -2.6, true)
		return s
	}

	// A server: a tower with drive bays.
	function server(cx, y, t = 'struct') {
		const c = tone(t)
		let s = halo(cx, y, 11, 1.4) + box(cx - 8.5, y, 17, 27, 5, t, 1.4)
		for (let i = 0; i < 3; i++) {
			const by = y - 23 + i * 5
			s += `<rect x="${r2(cx - 6)}" y="${r2(by)}" width="12" height="3" rx="0.8" fill="${c.side}"/><circle cx="${r2(cx + 4.4)}" cy="${r2(by + 1.5)}" r="0.6" fill="var(--top)"/>`
		}
		return s
	}

	// A link-layer switch: a flat box with a row of ports.
	function linkSwitch(cx, y, t = 'struct') {
		const c = tone(t)
		let s = halo(cx, y, 19, 1.4) + box(cx - 17, y, 34, 7, 5, t, 1.2)
		for (let i = 0; i < 6; i++) s += `<rect x="${r2(cx - 14 + i * 4.6)}" y="${r2(y - 5.2)}" width="3.2" height="2.6" rx="0.5" fill="var(--deep)"/>`
		s += `<circle cx="${r2(cx + 13)}" cy="${r2(y - 3.9)}" r="0.7" fill="${c.top}"/>`
		return s
	}

	// A cable between two parts, from (x1, y1) to (x2, y2). It lands on both: give it the ports' points.
	const cable = (x1, y1, x2, y2, t = 'struct') =>
		`<path d="M${r2(x1)} ${r2(y1)}L${r2(x2)} ${r2(y2)}" stroke="${tone(t).edge}" stroke-width="1.4" stroke-linecap="round"/>`

	// Plan view: seen from straight above, for scenes that need a path that bends, such as a road. Parts cast a soft
	// shadow down and to the right (filter fig-drop), which is what gives them height.

	// A road along the SVG path d, w wide, with a darker kerb. Pass fade to fade its ends out (an id from fadeMask)
	// where it runs off the stage, so it never stops in mid-air.
	const roadPath = (d, w, fade) =>
		`<g ${fade ? `mask="url(#${fade})"` : ''} fill="none">` +
		`<path d="${d}" stroke="var(--side)" stroke-width="${w + 1.5}"/>` +
		`<path d="${d}" stroke="var(--face)" stroke-width="${w}"/>` +
		`</g>`

	// A mask that fades whatever uses it out over its first `left` and last `right` units across the stage width w.
	const fadeMask = (id, w, h, left = 0, right = 0) =>
		`<defs><linearGradient id="${id}-g" gradientUnits="userSpaceOnUse" x1="0" x2="${w}">` +
		`<stop offset="0" stop-color="#fff" stop-opacity="${left ? 0 : 1}"/><stop offset="${left / w}" stop-color="#fff"/>` +
		`<stop offset="${1 - right / w}" stop-color="#fff"/><stop offset="1" stop-color="#fff" stop-opacity="${right ? 0 : 1}"/>` +
		`</linearGradient><mask id="${id}" maskUnits="userSpaceOnUse" x="0" y="-20" width="${w}" height="${h + 40}"><rect x="0" y="-20" width="${w}" height="${h + 40}" fill="url(#${id}-g)"/></mask></defs>`

	// A car from above, centred at (cx, cy), heading a radians (0 is to the right, y grows down). L long.
	function carTop(cx, cy, a, L, t = 'body') {
		const c = tone(t)
		// From above, the windows read as the darkest part and the roof between them as the body's lit top.
		const W = L * 0.46, X = (f) => r2(L * f), Y = (f) => r2(W * f)
		return `<g transform="translate(${r2(cx)} ${r2(cy)}) rotate(${r2((a * 180) / Math.PI)})" filter="url(#fig-drop)">` +
			`<path d="M${X(-0.44)} ${Y(-0.5)}H${X(0.36)}Q${X(0.5)} ${Y(-0.48)} ${X(0.5)} ${Y(-0.2)}V${Y(0.2)}Q${X(0.5)} ${Y(0.48)} ${X(0.36)} ${Y(0.5)}H${X(-0.44)}Q${X(-0.5)} ${Y(0.48)} ${X(-0.5)} ${Y(0.3)}V${Y(-0.3)}Q${X(-0.5)} ${Y(-0.48)} ${X(-0.44)} ${Y(-0.5)}Z" fill="${c.face}" stroke="${c.edge}" stroke-width="0.6"/>` +
			`<path d="M${X(0.06)} ${Y(-0.38)}Q${X(0.27)} ${Y(-0.42)} ${X(0.27)} ${Y(-0.3)}V${Y(0.3)}Q${X(0.27)} ${Y(0.42)} ${X(0.06)} ${Y(0.38)}Z" fill="var(--deep)"/>` +
			`<path d="M${X(-0.27)} ${Y(-0.36)}Q${X(-0.38)} ${Y(-0.38)} ${X(-0.38)} ${Y(-0.28)}V${Y(0.28)}Q${X(-0.38)} ${Y(0.38)} ${X(-0.27)} ${Y(0.36)}Z" fill="var(--deep)"/>` +
			`<rect x="${X(-0.255)}" y="${Y(-0.36)}" width="${X(0.3)}" height="${Y(0.72)}" rx="${Y(0.14)}" fill="${c.top}"/>` +
			`<path d="M${X(0.455)} ${Y(-0.34)}v${Y(0.14)}M${X(0.455)} ${Y(0.2)}v${Y(0.14)}" stroke="${c.top}" stroke-width="${r2(L * 0.03)}" stroke-linecap="round"/>` +
			`</g>`
	}

	// A toll booth from above at (cx, cy) on the roadside: an island with a kiosk and its roof, its long side along
	// heading a. The car being served stops beside it.
	function kioskTop(cx, cy, a, t = 'struct') {
		const c = tone(t)
		return `<g transform="translate(${r2(cx)} ${r2(cy)}) rotate(${r2((a * 180) / Math.PI)})" filter="url(#fig-drop)">` +
			`<rect x="-19" y="-5" width="38" height="10" rx="5" fill="${c.face}" stroke="${c.edge}" stroke-width="0.6"/>` +
			`<rect x="-8.5" y="-7.5" width="17" height="15" rx="2.2" fill="${c.top}" stroke="${c.edge}" stroke-width="0.6"/>` +
			`<path d="M-8.5 0H8.5" stroke="${c.edge}" stroke-width="0.5"/>` +
			`<rect x="-5.5" y="4.6" width="11" height="2" rx="0.6" fill="var(--glass)"/>` +
			`<circle cx="-14.5" cy="0" r="1.4" fill="var(--edge)"/><circle cx="14.5" cy="0" r="1.4" fill="var(--edge)"/>` +
			`</g>`
	}

	// A stop line across a road of width w at (cx, cy), for a road heading a.
	const stopLine = (cx, cy, a, w) =>
		`<path d="M${r2(cx - (Math.sin(a) * w) / 2)} ${r2(cy + (Math.cos(a) * w) / 2)}L${r2(cx + (Math.sin(a) * w) / 2)} ${r2(cy - (Math.cos(a) * w) / 2)}" stroke="var(--top)" stroke-width="1.6"/>`

	// A value the mechanism carries, such as a key or a header, on a capsule with no outline, as Apple draws a token. name is the book's
	// symbol: one letter, or a letter and a subscript ('SA' draws S with a small A). a, from 0 to 1, eases it in.
	function chip(cx, cy, name, value, t = 'struct', a = 1) {
		if (a <= 0) return ''
		const c = tone(t)
		const label = `${name[0]}${name[1] ? `<tspan font-size="8.5" dy="2.5">${name[1]}</tspan><tspan dy="-2.5">` : '<tspan>'} = ${value}</tspan>`
		const w = (name.length + 3 + String(value).length) * 6.3 + 14, h = 19
		const ink = t === 'lit' ? 'var(--on-lit)' : t === 'body' ? 'var(--on-body)' : 'var(--ink)'
		return `<g transform="translate(${r2(cx)} ${r2(cy)}) scale(${r2(0.9 + 0.1 * a)})" opacity="${r2(a)}" filter="url(#fig-drop)">` +
			`<rect x="${r2(-w / 2)}" y="${-h / 2}" width="${r2(w)}" height="${h}" rx="${h / 2}" fill="${c.face}"/>` +
			`<text x="0" y="4" text-anchor="middle" fill="${ink}">${label}</text></g>`
	}

	// A bit, as a tile s across centred at (cx, cy), with its value on it and a lighter strip along its top edge. flip,
	// from 0 to 1, turns it over like a card: it narrows to an edge and comes back showing the other value. a eases it in.
	function bit(cx, cy, s, value, t = 'struct', flip = 0, a = 1) {
		if (a <= 0) return ''
		const c = tone(t)
		const shown = flip >= 0.5 ? 1 - value : value
		const k = 0.9 + 0.1 * a, sy = Math.max(0.04, Math.abs(Math.cos(Math.PI * flip)))
		const ink = t === 'lit' ? 'var(--on-lit)' : t === 'body' ? 'var(--on-body)' : 'var(--ink)'
		const h = s / 2, r = s * 0.24
		return `<g transform="translate(${r2(cx)} ${r2(cy)}) scale(${r2(k)} ${r2(k * sy)})" opacity="${r2(a)}" filter="url(#fig-drop)">` +
			`<rect x="${r2(-h)}" y="${r2(-h)}" width="${r2(s)}" height="${r2(s)}" rx="${r2(r)}" fill="${c.face}"/>` +
			`<path d="M${r2(-h + r)} ${r2(-h + 0.9)}H${r2(h - r)}" stroke="${c.top}" stroke-width="1.2" stroke-linecap="round"/>` +
			`<text x="0" y="0" dy="0.35em" text-anchor="middle" style="font-size:${r2(s * 0.5)}px" fill="${ink}">${shown}</text></g>`
	}

	window.DisceParts = { defs, halo, box, cylinder, laptop, router, server, linkSwitch, cable, roadPath, fadeMask, carTop, kioskTop, stopLine, chip, bit }
})()
