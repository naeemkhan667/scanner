/**
 * Film thickness Display dialer — browser demo (no Node).
 * Params from URL query string and/or the form fields.
 *
 * Example:
 *   dialer.html?target=15&high=18&low=12&bolts=24&cycleMin=8&product=PE&temp=47.2
 */

(function () {
  "use strict";

  const canvas = document.getElementById("stage");
  const ctx = canvas.getContext("2d");
  const statusLine = document.getElementById("statusLine");

  const defaults = {
    target: 15,
    high: 18,
    low: 12,
    bolts: 24,
    cycleMin: 8,
    temp: 47.2,
    product: "",
    rolls: 0,
  };

  function readUrlParams() {
    const q = new URLSearchParams(location.search);
    const num = (key, fallback) => {
      const v = q.get(key);
      if (v === null || v === "") return fallback;
      const n = Number(v);
      return Number.isFinite(n) ? n : fallback;
    };
    return {
      target: num("target", defaults.target),
      high: num("high", defaults.high),
      low: num("low", defaults.low),
      bolts: Math.max(4, Math.round(num("bolts", defaults.bolts))),
      cycleMin: Math.max(0.1, num("cycleMin", defaults.cycleMin)),
      temp: num("temp", defaults.temp),
      product: q.get("product") ?? defaults.product,
      rolls: Math.max(0, Math.round(num("rolls", defaults.rolls))),
    };
  }

  const state = {
    ...readUrlParams(),
    position: 0,
    thickness: 0,
    profile: [],
    maxUm: 0,
    avgUm: 0,
    minUm: 0,
    sigma2: 0,
    sumUm: 0,
    sumSqUm: 0,
    sampleCount: 0,
    isRunning: false,
    timerId: null,
    status: "Ready — click Process for demo scan",
  };

  function rebuildProfile() {
    const n = state.bolts;
    const next = new Array(n);
    for (let i = 0; i < n; i++) {
      next[i] = state.profile[i] != null ? state.profile[i] : state.target;
    }
    state.profile = next;
  }

  function stepMs() {
    return (state.cycleMin * 60 * 1000) / state.bolts;
  }

  function fillFormFromState() {
    document.getElementById("pTarget").value = state.target;
    document.getElementById("pHigh").value = state.high;
    document.getElementById("pLow").value = state.low;
    document.getElementById("pBolts").value = state.bolts;
    document.getElementById("pCycleMin").value = state.cycleMin;
    document.getElementById("pTemp").value = state.temp;
    document.getElementById("pProduct").value = state.product;
    document.getElementById("pRolls").value = state.rolls;
  }

  function applyFormToState() {
    const n = (id, fallback) => {
      const v = Number(document.getElementById(id).value);
      return Number.isFinite(v) ? v : fallback;
    };
    state.target = n("pTarget", state.target);
    state.high = n("pHigh", state.high);
    state.low = n("pLow", state.low);
    state.bolts = Math.max(4, Math.round(n("pBolts", state.bolts)));
    state.cycleMin = Math.max(0.1, n("pCycleMin", state.cycleMin));
    state.temp = n("pTemp", state.temp);
    state.product = document.getElementById("pProduct").value;
    state.rolls = Math.max(0, Math.round(n("pRolls", state.rolls)));
    rebuildProfile();
    if (state.position > state.bolts) state.position = state.bolts;
    state.status = `Params applied — full cycle ${state.cycleMin} min (${(stepMs() / 1000).toFixed(1)} s / bolt)`;
    updateStatus();
    draw();
    // keep timer pace in sync if running
    if (state.isRunning) {
      stopTimer();
      startTimer();
    }
  }

  function boltAngle(bolt1Based, bolts) {
    return (2 * Math.PI * (bolt1Based - 1)) / bolts - Math.PI / 2;
  }

  /** Demo thickness: mild wave around target, varies by bolt */
  function demoThickness(bolt1Based) {
    const t = state.target;
    const wave =
      Math.sin(((bolt1Based - 1) / state.bolts) * Math.PI * 2) * 2.2 +
      Math.sin(((bolt1Based - 1) / state.bolts) * Math.PI * 6) * 0.8;
    const noise = (Math.random() - 0.5) * 0.6;
    return Math.max(0, +(t + wave + noise).toFixed(1));
  }

  function pushSample(microns) {
    state.thickness = microns;
    state.position = (state.position % state.bolts) + 1;
    state.profile[state.position - 1] = microns;

    if (state.sampleCount === 0) {
      state.minUm = microns;
      state.maxUm = microns;
    } else {
      if (microns < state.minUm) state.minUm = microns;
      if (microns > state.maxUm) state.maxUm = microns;
    }
    state.sumUm += microns;
    state.sumSqUm += microns * microns;
    state.sampleCount++;
    state.avgUm = +(state.sumUm / state.sampleCount).toFixed(1);

    if (state.sampleCount > 1) {
      const mean = state.sumUm / state.sampleCount;
      let variance = state.sumSqUm / state.sampleCount - mean * mean;
      if (variance < 0) variance = 0;
      state.sigma2 = +(2 * Math.sqrt(variance)).toFixed(1);
    }

    state.status = `Demo live — bolt ${state.position}/${state.bolts}  ${microns} µm`;
    updateStatus();
    draw();
  }

  function updateStatus() {
    statusLine.textContent = state.status;
    statusLine.style.color = state.isRunning ? "#7CFC00" : "#FFD700";
  }

  function draw() {
    const W = canvas.width;
    const H = canvas.height;
    const bolts = state.bolts;
    const target = Math.max(0.1, state.target);

    ctx.clearRect(0, 0, W, H);
    ctx.fillStyle = "#1c3048";
    ctx.fillRect(0, 0, W, H);

    // Left panels
    ctx.fillStyle = "rgb(160,200,230)";
    ctx.fillRect(20, 20, 250, 210);
    ctx.fillRect(20, 420, 250, 160);

    ctx.fillStyle = "#000";
    ctx.font = "bold 14px Segoe UI, sans-serif";
    const lines = [
      [`High alarm:  ${state.high.toFixed(1)}`, 30],
      [`Target:      ${state.target.toFixed(1)}`, 55],
      [`Low alarm:   ${state.low.toFixed(1)}`, 80],
      [`Product:     ${state.product}`, 105],
      [`Data`, 140],
      [`Rolls:       ${state.rolls}`, 165],
      [`Position:    ${state.position}`, 190],
    ];
    for (const [text, y] of lines) ctx.fillText(text, 30, y);

    // Big thickness
    ctx.fillStyle = "#fff";
    ctx.fillRect(20, 250, 250, 140);
    ctx.strokeStyle = "#000";
    ctx.lineWidth = 2;
    ctx.strokeRect(20, 250, 250, 140);

    let thickColor = "#000";
    if (state.high > 0 && state.thickness > state.high) thickColor = "#c00";
    else if (state.low > 0 && state.thickness < state.low && state.sampleCount > 0)
      thickColor = "#d60";
    ctx.fillStyle = thickColor;
    ctx.font = "bold 64px Consolas, monospace";
    ctx.fillText(state.thickness.toFixed(1), 50, 345);

    ctx.fillStyle = "#000";
    ctx.font = "bold 15px Consolas, monospace";
    ctx.fillText(`MAX:  ${state.maxUm.toFixed(1)}`, 30, 450);
    ctx.fillText(`AVG:  ${state.avgUm.toFixed(1)}`, 30, 475);
    ctx.fillText(`MIN:  ${state.minUm.toFixed(1)}`, 30, 500);
    ctx.fillText(`2σ:   ${state.sigma2.toFixed(1)}`, 30, 525);
    ctx.fillText(`Temp: ${state.temp.toFixed(1)}`, 30, 550);

    ctx.fillStyle = state.isRunning ? "#7CFC00" : "#FFD700";
    ctx.font = "13px Segoe UI, sans-serif";
    ctx.fillText(state.status, 290, 36);
    ctx.fillStyle = "#ccc";
    ctx.fillText(
      `Cycle: ${state.cycleMin} min  |  step: ${(stepMs() / 1000).toFixed(1)} s  |  bolts: ${bolts}`,
      290,
      56
    );

    // Dialer
    const cx = 620;
    const cy = 320;
    const outerR = 250;
    const labelR = 275;
    const baseR = 180;

    ctx.strokeStyle = "#fff";
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(cx, cy, outerR, 0, Math.PI * 2);
    ctx.stroke();

    ctx.strokeStyle = "rgba(180,220,240,0.9)";
    ctx.lineWidth = 1;
    for (const frac of [0.25, 0.5, 0.75, 1]) {
      ctx.beginPath();
      ctx.arc(cx, cy, baseR * frac, 0, Math.PI * 2);
      ctx.stroke();
    }

    // Rim arcs by alarm
    for (let b = 1; b <= bolts; b++) {
      const um = state.profile[b - 1] ?? target;
      let color = "#32cd32";
      if (state.high > 0 && um > state.high) color = "#f00";
      else if (state.low > 0 && um < state.low) color = "#ffd700";
      const start = -Math.PI / 2 + ((b - 1) * 2 * Math.PI) / bolts;
      const end = start + (2 * Math.PI) / bolts;
      ctx.strokeStyle = color;
      ctx.lineWidth = 8;
      ctx.beginPath();
      ctx.arc(cx, cy, outerR, start, end);
      ctx.stroke();
    }

    // Spokes + numbers
    ctx.strokeStyle = "rgba(200,230,255,0.85)";
    ctx.lineWidth = 1;
    ctx.fillStyle = "#fff";
    ctx.font = "bold 12px Consolas, monospace";
    for (let b = 1; b <= bolts; b++) {
      const ang = boltAngle(b, bolts);
      ctx.beginPath();
      ctx.moveTo(cx, cy);
      ctx.lineTo(cx + outerR * Math.cos(ang), cy + outerR * Math.sin(ang));
      ctx.stroke();
      const lx = cx + labelR * Math.cos(ang);
      const ly = cy + labelR * Math.sin(ang);
      ctx.fillText(String(b), lx - 8, ly + 4);
    }

    // Target circle
    ctx.strokeStyle = "#0f0";
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(cx, cy, baseR, 0, Math.PI * 2);
    ctx.stroke();

    // Profile polygon
    const pts = [];
    for (let i = 0; i < bolts; i++) {
      const ang = boltAngle(i + 1, bolts);
      let ratio = (state.profile[i] ?? target) / target;
      if (ratio < 0.35) ratio = 0.35;
      if (ratio > 1.6) ratio = 1.6;
      const r = baseR * ratio;
      pts.push([cx + r * Math.cos(ang), cy + r * Math.sin(ang)]);
    }
    ctx.beginPath();
    ctx.moveTo(pts[0][0], pts[0][1]);
    for (let i = 1; i < pts.length; i++) ctx.lineTo(pts[i][0], pts[i][1]);
    ctx.closePath();
    ctx.fillStyle = "rgba(0,200,80,0.25)";
    ctx.fill();
    ctx.strokeStyle = "#0f0";
    ctx.lineWidth = 3;
    ctx.stroke();

    // Needle
    if (state.position >= 1) {
      const pos = Math.min(bolts, Math.max(1, state.position));
      const nAng = boltAngle(pos, bolts);
      const nx = cx + (outerR - 8) * Math.cos(nAng);
      const ny = cy + (outerR - 8) * Math.sin(nAng);
      ctx.strokeStyle = "#0f0";
      ctx.lineWidth = 3;
      ctx.beginPath();
      ctx.moveTo(cx, cy);
      ctx.lineTo(nx, ny);
      ctx.stroke();
      ctx.fillStyle = "#ff0";
      ctx.beginPath();
      ctx.arc(nx, ny, 6, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.fillStyle = "#0f0";
    ctx.beginPath();
    ctx.arc(cx, cy, 5, 0, Math.PI * 2);
    ctx.fill();
  }

  function tick() {
    if (!state.isRunning) return;
    pushSample(demoThickness(state.position % state.bolts + 1));
  }

  function startTimer() {
    stopTimer();
    state.timerId = setInterval(tick, stepMs());
  }

  function stopTimer() {
    if (state.timerId != null) {
      clearInterval(state.timerId);
      state.timerId = null;
    }
  }

  function toggleProcess() {
    const btn = document.getElementById("btnProcess");
    if (!state.isRunning) {
      applyFormToState();
      state.isRunning = true;
      btn.textContent = "Running...";
      btn.classList.add("running");
      state.status = `Demo scanning — ${state.cycleMin} min / revolution`;
      updateStatus();
      startTimer();
      tick(); // first sample immediately
    } else {
      state.isRunning = false;
      stopTimer();
      btn.textContent = "Process";
      btn.classList.remove("running");
      state.status = "Paused";
      updateStatus();
      draw();
    }
  }

  // Init
  rebuildProfile();
  fillFormFromState();
  updateStatus();
  draw();

  document.getElementById("btnApply").addEventListener("click", applyFormToState);
  document.getElementById("btnProcess").addEventListener("click", toggleProcess);
  document.getElementById("btnDisplay").addEventListener("click", draw);
  document.getElementById("btnNextRoll").addEventListener("click", () => {
    state.rolls += 1;
    document.getElementById("pRolls").value = state.rolls;
    draw();
  });
})();
