/* The hamster. Two drawings share one body in the page: `run` from the side, for the tunnels, and `sit` from the
   front, for the rooms. Everything that moves is a number eased toward a target in step(), so he can change his mind
   halfway through anything. burrow.js tells him where to be; he doesn't know what a room is. */
"use strict";
(() => {
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");

  const SIT = `
  <svg class="sit" viewBox="0 0 200 200" width="200" height="200">
    <g class="whole">
      <ellipse cx="74" cy="189" rx="19" ry="8" fill="var(--skin)"/><ellipse cx="126" cy="189" rx="19" ry="8" fill="var(--skin)"/>
      <path d="M100 78C152 78 168 128 162 160 157 187 131 193 100 193 69 193 43 187 38 160 32 128 48 78 100 78Z" fill="var(--fur)"/>
      <path d="M100 104C130 104 140 134 136 161 133 183 119 191 100 191 81 191 67 183 64 161 60 134 70 104 100 104Z" fill="var(--cream)"/>
      <g class="head">
        <g class="earL"><circle cx="58" cy="38" r="17" fill="var(--fur-dark)"/><circle cx="59" cy="40" r="9.5" fill="var(--skin)"/></g>
        <g class="earR"><circle cx="142" cy="38" r="17" fill="var(--fur-dark)"/><circle cx="141" cy="40" r="9.5" fill="var(--skin)"/></g>
        <path d="M100 25C140 25 160 50 160 80 160 110 134 124 100 124 66 124 40 110 40 80 40 50 60 25 100 25Z" fill="var(--fur)"/>
        <path d="M100 25C114 38 113 58 107 74L93 74C87 58 86 38 100 25Z" fill="var(--cream)"/>
        <g class="chL"><ellipse cx="66" cy="97" rx="25" ry="22" fill="var(--cream)"/></g>
        <g class="chR"><ellipse cx="134" cy="97" rx="25" ry="22" fill="var(--cream)"/></g>
        <ellipse cx="100" cy="95" rx="20" ry="17" fill="var(--cream)"/>
        <g class="eyes">
          <g class="open"><circle cx="75" cy="72" r="8.4" fill="var(--eye)"/><circle cx="125" cy="72" r="8.4" fill="var(--eye)"/>
            <g class="glint"><circle cx="78" cy="69" r="2.7" fill="var(--paper)"/><circle cx="128" cy="69" r="2.7" fill="var(--paper)"/></g></g>
          <path class="shut" d="M66 73q9 7 18 0M116 73q9 7 18 0" fill="none" stroke="var(--eye)" stroke-width="3.6" stroke-linecap="round"/>
        </g>
        <path class="nose" d="M94 85q6-4 12 0-1 6-6 7-5-1-6-7Z" fill="var(--skin)" stroke="var(--fur-dark)" stroke-width="1.4"/>
        <g class="mouth"><path d="M91 98q5 5 9-1 4 6 9 1" fill="none" stroke="var(--eye)" stroke-width="2.6" stroke-linecap="round"/><path d="M96.4 100.4h7.2v6.4h-7.2Z" fill="var(--paper)"/></g>
        <ellipse class="gape" cx="100" cy="102" rx="9" ry="8" fill="var(--eye)"/>
        <g class="mask"><path d="M42 60q58-14 116 0v7q-12 25-34 25-17 0-24-15-7 15-24 15-22 0-34-25Z" fill="var(--board-violet)"/><path d="M65 74q10 7 20 0M115 74q10 7 20 0" fill="none" stroke="var(--eye)" stroke-width="3" stroke-linecap="round"/></g>
      </g>
      <g class="held"><rect x="78" y="112" width="44" height="34" rx="6" fill="var(--copy)"/><path d="M86 123h28M86 133h18" stroke="var(--on-copy)" stroke-width="4" stroke-linecap="round"/></g>
      <path class="armL" fill="none" stroke="var(--fur-dark)" stroke-width="17" stroke-linecap="round"/><circle class="pawL" r="8.5" fill="var(--skin)"/>
      <path class="armR" fill="none" stroke="var(--fur-dark)" stroke-width="17" stroke-linecap="round"/><circle class="pawR" r="8.5" fill="var(--skin)"/>
    </g>
  </svg>`;

  const RUN = `
  <svg class="run" viewBox="0 0 200 140" width="200" height="140">
    <circle cx="24" cy="92" r="7" fill="var(--skin)"/>
    <g fill="none" stroke="var(--fur-dark)" stroke-width="13" stroke-linecap="round"><path class="l0"/><path class="l1"/></g>
    <path d="M26 96C24 56 62 38 104 40 142 42 164 62 164 90 164 118 136 126 98 126 58 126 28 124 26 96Z" fill="var(--fur)"/>
    <path d="M40 108C70 124 126 124 154 104 148 122 126 127 98 127 68 127 46 124 40 108Z" fill="var(--cream)"/>
    <path d="M50 62C70 44 100 40 122 44 104 56 76 62 50 62Z" fill="var(--fur-dark)"/>
    <g class="rhead">
      <circle cx="132" cy="42" r="14" fill="var(--fur-dark)"/><circle cx="134" cy="44" r="7.5" fill="var(--skin)"/>
      <path d="M118 78C116 54 134 42 154 44 176 47 190 64 190 80 190 98 172 108 150 108 130 108 120 98 118 78Z" fill="var(--fur)"/>
      <g class="rch"><ellipse cx="152" cy="91" rx="25" ry="18" fill="var(--cream)"/></g>
      <circle class="reye" cx="166" cy="67" r="7.4" fill="var(--eye)"/><circle cx="168.5" cy="64.5" r="2.4" fill="var(--paper)"/>
      <circle cx="189" cy="80" r="5" fill="var(--skin)"/>
    </g>
    <g fill="none" stroke="var(--skin)" stroke-width="13" stroke-linecap="round"><path class="l2"/><path class="l3"/></g>
  </svg>`;

  const POSES = {
    rest: [80, 146, 120, 146], up: [30, 46, 170, 46], eyes: [77, 73, 123, 73], hold: [80, 138, 120, 138],
    push: [34, 112, 52, 126], wave: [80, 146, 168, 42], mouth: [88, 112, 112, 112], belly: [66, 152, 134, 152],
  };

  class Hamster {
    constructor(el, pet) {
      this.el = el; this.pet = pet;
      el.innerHTML = SIT + RUN + `<span class="word"></span>`;
      const $ = s => el.querySelector(s);
      this.n = { sit: $(".sit"), run: $(".run"), whole: $(".whole"), head: $(".head"), chL: $(".chL"), chR: $(".chR"), rch: $(".rch"),
        open: $(".open"), shut: $(".shut"), glint: $(".glint"), nose: $(".nose"), mouth: $(".mouth"), gape: $(".gape"), mask: $(".mask"), held: $(".held"),
        armL: $(".armL"), armR: $(".armR"), pawL: $(".pawL"), pawR: $(".pawR"), rhead: $(".rhead"), l: [0, 1, 2, 3].map(i => $(".l" + i)), word: $(".word") };
      this.size = 1; this.x = 0; this.y = 0; this.ang = 0; this.flip = 1; this.mode = "sit"; this.phase = 0; this.climb = 0;
      this.arms = [...POSES.rest]; this.pose = "rest"; this.cheeks = .35; this.cheekV = 0; this.cheekTo = .35;
      this.look = [0, 0]; this.lookTo = [0, 0]; this.tilt = 0; this.tiltTo = 0; this.sq = 0; this.sqV = 0;
      this.jump = 0; this.jumpV = 0; this.blink = 0; this.gape = 0; this.gapeTo = 0; this.chew = 0; this.shake = 0;
      this.holding = false; this.masked = false; this.asleep = false; this.until = 0;
    }
    /* what he does, for a while: a pose of the paws, held for `ms` */
    do(pose, ms = 900) { this.pose = pose; clearTimeout(this.poseT); if (ms) this.poseT = setTimeout(() => { this.pose = "rest"; this.wake?.(); }, ms); this.wake?.(); }
    say(text, ms = 1300) {
      const w = this.n.word; w.textContent = text; w.classList.add("on");
      clearTimeout(this.wordT); this.wordT = setTimeout(() => w.classList.remove("on"), ms);
    }
    full(v) { this.cheekTo = clamp(v, 0, 1); this.wake?.(); }
    munch() { this.chew = 1; this.sqV -= 2.4; this.gapeTo = 0; this.wake?.(); }
    open() { this.gapeTo = 1; this.wake?.(); }
    hop(v = 560) { if (this.jump < 1) { this.jumpV = v; this.sqV += 3; } this.wake?.(); }
    squash(v = 5) { this.sqV -= v; this.wake?.(); }
    blinkNow() { this.blink = 1; this.wake?.(); }
    mouthAt() { return { x: this.x, y: this.y - 98 * this.size - this.jump }; }
    get busy() {
      const a = POSES[this.pose];
      return this.mode === "run" || this.jump > .1 || Math.abs(this.sq) + Math.abs(this.sqV) > .02 || this.blink > 0 || this.chew > 0 || this.shake > 0
        || Math.abs(this.cheekTo - this.cheeks) + Math.abs(this.cheekV) > .004 || Math.abs(this.gapeTo - this.gape) > .02
        || this.arms.some((v, i) => Math.abs(v - a[i]) > .4) || Math.hypot(this.lookTo[0] - this.look[0], this.lookTo[1] - this.look[1]) > .05 || Math.abs(this.tiltTo - this.tilt) > .1;
    }
    step(dt) {
      const e = k => 1 - Math.exp(-k * dt), n = this.n;
      const spring = (v, vel, to, k, c) => { vel += ((to - v) * k - vel * c) * dt; return [v + vel * dt, vel]; };
      if (reduced.matches) { this.cheeks = this.cheekTo; this.cheekV = this.sq = this.sqV = this.jump = this.jumpV = this.chew = this.shake = 0; this.arms = [...POSES[this.pose]]; }
      else {
        [this.cheeks, this.cheekV] = spring(this.cheeks, this.cheekV, this.cheekTo, 210, 15);
        [this.sq, this.sqV] = spring(this.sq, this.sqV, 0, 340, 19);
        this.jumpV -= 2300 * dt; this.jump += this.jumpV * dt;
        if (this.jump <= 0) { if (this.jumpV < -200) { this.sqV -= 4.5; this.onLand?.(); } this.jump = 0; this.jumpV = 0; }
        const a = POSES[this.pose]; this.arms = this.arms.map((v, i) => v + (a[i] - v) * e(17));
      }
      this.look = this.look.map((v, i) => v + (this.lookTo[i] - v) * e(13));
      this.tilt += (this.tiltTo - this.tilt) * e(10); this.gape += (this.gapeTo - this.gape) * e(22);
      this.blink = Math.max(0, this.blink - dt * 6); this.chew = Math.max(0, this.chew - dt * 1.7); this.shake = Math.max(0, this.shake - dt * 1.1);
      this.t = (this.t || 0) + dt;

      const run = this.mode === "run", s = this.size; n.word.style.bottom = (run ? 90 : 190) * s + "px";
      n.sit.style.display = run ? "none" : ""; n.run.style.display = run ? "" : "none";
      this.el.style.transform = `translate3d(${this.x.toFixed(1)}px,${(this.y - this.jump).toFixed(1)}px,0)`;
      this.pet.style.transform = `translate3d(${(this.x - this.pet.offsetWidth / 2).toFixed(1)}px,${(this.y - this.pet.offsetHeight - this.jump).toFixed(1)}px,0)`;

      if (run) {
        this.phase += dt * 21;
        const bob = Math.abs(Math.sin(this.phase)) * 5, r = s * .74;
        // the ground is under his feet on a floor, and through his middle in a shaft
        n.run.style.transformOrigin = "0 0";
        n.run.style.transform = `rotate(${this.ang.toFixed(3)}rad) scale(${r},${r * this.flip}) translate(-100px,${(-133 + 48 * this.climb - bob * (1 - this.climb)).toFixed(1)}px)`;
        n.rch.setAttribute("transform", `translate(146 90) scale(${(.55 + this.cheeks * 1.05).toFixed(3)}) translate(-146 -90)`);
        n.rhead.setAttribute("transform", `rotate(${(Math.sin(this.phase + .6) * 3).toFixed(2)} 130 90)`);
        [[56, 0], [126, .5], [66, Math.PI], [138, Math.PI + .5]].forEach(([hx, ph], i) => {
          const a = this.phase + ph, fx = hx + Math.cos(a) * 17, fy = 126 - Math.max(0, Math.sin(a)) * 12;
          n.l[i].setAttribute("d", `M${hx} 112Q${hx + 2} 122 ${fx.toFixed(1)} ${fy.toFixed(1)}`);
        });
        return;
      }
      const q = clamp(this.sq, -.28, .28), breathe = this.asleep ? Math.sin(this.t * 1.8) * .012 : 0;
      n.sit.style.transform = `translate(${-100 * s}px,${-194 * s}px) scale(${s})`; n.sit.style.transformOrigin = "0 0";
      n.whole.setAttribute("transform", `translate(100 193) scale(${(1 - q * .8).toFixed(3)} ${(1 + q + breathe).toFixed(3)}) translate(-100 -193)`);
      const wob = this.shake > 0 ? Math.sin(this.shake * 26) * 7 * this.shake : 0, ch = this.chew > 0 ? Math.sin(this.chew * 34) * .07 * this.chew : 0;
      const [lx, ly] = this.look;
      n.head.setAttribute("transform", `translate(${(lx * 4 + wob).toFixed(2)} ${(ly * 4 + (this.asleep ? 9 : 0)).toFixed(2)}) rotate(${this.tilt.toFixed(2)} 100 110)`);
      const k = .62 + this.cheeks * .98;
      n.chL.setAttribute("transform", `translate(84 95) scale(${(k + ch).toFixed(3)} ${(k - ch).toFixed(3)}) translate(-84 -95)`);
      n.chR.setAttribute("transform", `translate(116 95) scale(${(k - ch).toFixed(3)} ${(k + ch).toFixed(3)}) translate(-116 -95)`);
      const closed = this.asleep || this.blink > .25 || this.pose === "eyes";
      n.open.style.display = closed ? "none" : ""; n.shut.style.display = closed ? "" : "none";
      n.open.setAttribute("transform", `translate(${(lx * 3).toFixed(2)} ${(ly * 3).toFixed(2)})`); n.glint.setAttribute("transform", `translate(${(lx * 1.6).toFixed(2)} ${(ly * 1.6).toFixed(2)})`);
      n.mask.style.display = this.masked ? "" : "none"; n.held.style.display = this.holding ? "" : "none";
      n.gape.style.display = this.gape > .12 ? "" : "none"; n.mouth.style.display = this.gape > .12 ? "none" : "";
      n.gape.setAttribute("transform", `translate(100 102) scale(${this.gape.toFixed(3)}) translate(-100 -102)`);
      const [ax, ay, bx, by] = this.arms;
      n.armL.setAttribute("d", `M58 132Q${((58 + ax) / 2 - 8).toFixed(1)} ${((132 + ay) / 2 + 4).toFixed(1)} ${ax.toFixed(1)} ${ay.toFixed(1)}`);
      n.armR.setAttribute("d", `M142 132Q${((142 + bx) / 2 + 8).toFixed(1)} ${((132 + by) / 2 + 4).toFixed(1)} ${bx.toFixed(1)} ${by.toFixed(1)}`);
      n.pawL.setAttribute("cx", ax.toFixed(1)); n.pawL.setAttribute("cy", ay.toFixed(1)); n.pawR.setAttribute("cx", bx.toFixed(1)); n.pawR.setAttribute("cy", by.toFixed(1));
    }
  }
  window.Hamster = Hamster;
})();
