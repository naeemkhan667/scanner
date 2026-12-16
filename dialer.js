/**
 * Blown-film thickness HMI — Process / More / Display
 * Live COM via Web Serial (Chrome/Edge). Demo fallback if no port.
 *
 * Open in Chrome/Edge. Serial needs https or http://localhost (not always file://).
 * Example: dialer.html?port=COM2&baud=57600&vzero=0.31&channel=0&modbus=010300000008440C&scale=100.3
 */
(function () {
  "use strict";

  const DEFAULT_MODBUS = "010300000008440C";
  const STORE_KEY = "filmHmiParams";
  const $ = (id) => document.getElementById(id);
  const Q = new URLSearchParams(location.search);

  function loadSaved() {
    try {
      const raw = localStorage.getItem(STORE_KEY);
      return raw ? JSON.parse(raw) : {};
    } catch (_) {
      return {};
    }
  }

  const SAVED = loadSaved();

  function urlNum(key, fallback) {
    const v = Q.get(key);
    if (v !== null && v !== "") {
      const n = Number(v);
      if (Number.isFinite(n)) return n;
    }
    const s = SAVED[key];
    if (s !== undefined && s !== null && s !== "") {
      const n = Number(s);
      if (Number.isFinite(n)) return n;
    }
    return fallback;
  }

  function urlStr(key, fallback) {
    const v = Q.get(key);
    if (v !== null && v !== "") return v;
    const s = SAVED[key];
    if (s !== undefined && s !== null && s !== "") return String(s);
    return fallback;
  }

  function normalizePort(name) {
    const s = String(name || "COM1").trim().toUpperCase();
    return /^COM\d+$/.test(s) ? s : "COM1";
  }

  function crc16Modbus(bytes) {
    let crc = 0xffff;
    for (let i = 0; i < bytes.length; i++) {
      crc ^= bytes[i];
      for (let b = 0; b < 8; b++) crc = crc & 1 ? (crc >> 1) ^ 0xa001 : crc >> 1;
    }
    return crc & 0xffff;
  }

  function parseModbusHex(hex) {
    const clean = String(hex || "").replace(/[^0-9a-fA-F]/g, "");
    if (clean.length < 4 || clean.length % 2 !== 0) {
      throw new Error("Modbus hex must be even length");
    }
    const bytes = [];
    for (let i = 0; i < clean.length; i += 2) bytes.push(parseInt(clean.slice(i, i + 2), 16));
    if (bytes.length === 6) {
      const crc = crc16Modbus(bytes);
      bytes.push(crc & 0xff, (crc >> 8) & 0xff);
    }
    return new Uint8Array(bytes);
  }

  function modbusToHex(u8) {
    return Array.from(u8)
      .map((b) => b.toString(16).padStart(2, "0").toUpperCase())
      .join("");
  }

  const state = {
    screen: "process",
    cycleMin: urlNum("cycleMin", 8),
    measure: urlNum("measure", 0.1),
    measureOn: urlStr("measureOn", "1") !== "0",
    bolts: Math.max(4, Math.round(urlNum("bolts", 24))),
    temp: urlNum("temp", 25),
    target: urlNum("target", 15),
    high: urlNum("high", 0),
    low: urlNum("low", 0),
    lang: urlStr("lang", "English"),
    resL: urlNum("resL", 20),
    resM: urlNum("resM", 10),
    resH: urlNum("resH", 5),
    product: urlStr("product", ""),
    rolls: Math.max(0, Math.round(urlNum("rolls", 0))),
    alarmOn: urlStr("alarmOn", "1") !== "0",
    bubble: urlStr("bubble", "Sensor"),
    reverse: urlStr("reverse", "0") === "1",
    zeroRot: Math.round(urlNum("zeroRot", 1)),
    headerScale: urlNum("scale", 100.3),
    boltRot: Math.round(urlNum("boltRot", 24)),
    portName: normalizePort(urlStr("port", "COM1")),
    baud: Math.max(1200, Math.round(urlNum("baud", 57600))),
    channel: Math.max(0, Math.min(2, Math.round(urlNum("channel", 0)))),
    modbusHex: urlStr("modbus", DEFAULT_MODBUS).replace(/\s/g, "").toUpperCase(),
    vZero: urlNum("vzero", 0.31),
    position: 0,
    bolt: 0,
    thickness: 0,
    volts: 0.31,
    profile: [],
    maxUm: 0,
    avgUm: 0,
    minUm: 0,
    sigma2: 0,
    sumUm: 0,
    sumSqUm: 0,
    sampleCount: 0,
    running: false,
    live: false,
    demo: false,
    timerId: null,
    rafId: null,
    needleBolt: 0,
    animFromBolt: 0,
    animToBolt: 0,
    animFromUm: 0,
    animToUm: 0,
    animFromProfile: 0,
    animBoltIndex: 0,
    animStart: 0,
    animDur: 1,
    shownUm: 0,
    port: null,
    reader: null,
    writer: null,
    rx: [],
    status: "Ready — Connect COM for live scan, or Process for demo",
  };

  function rebuildProfile() {
    const n = state.bolts;
    const next = new Array(n);
    for (let i = 0; i < n; i++) next[i] = state.profile[i] != null ? state.profile[i] : state.target;
    state.profile = next;
  }

  function readInputs() {
    const n = (id, fb) => {
      const el = $(id);
      if (!el) return fb;
      const v = Number(el.value);
      return Number.isFinite(v) ? v : fb;
    };
    state.cycleMin = Math.max(0.1, n("inCycle", state.cycleMin));
    state.measure = Math.max(0.1, n("inMeasure", state.measure));
    state.measureOn = $("chkMeasure").checked;
    state.bolts = Math.max(4, Math.round(n("inBolts", state.bolts)));
    state.temp = n("inTemp", state.temp);
    if ($("inTemp").tagName !== "INPUT") {
      /* display div */
    } else {
      state.temp = n("inTemp", state.temp);
    }
    state.target = n("inTarget", state.target);
    state.high = n("inHigh", state.high);
    state.low = n("inLow", state.low);
    state.lang = $("inLang").value;
    state.resL = n("inResL", state.resL);
    state.resM = n("inResM", state.resM);
    state.resH = n("inResH", state.resH);
    state.bubble = $("inBubble").value || "Sensor";
    state.zeroRot = Math.round(n("inZeroRot", state.zeroRot));
    state.headerScale = n("inHeader", state.headerScale);
    state.boltRot = Math.round(n("inBoltRot", state.boltRot));
    if (state.boltRot >= 4) state.bolts = state.boltRot;
    state.portName = normalizePort($("inPort").value);
    state.baud = Math.max(1200, Math.round(n("inBaud", state.baud)));
    state.vZero = n("inVZero", state.vZero);
    state.channel = Math.max(0, Math.min(2, Math.round(n("inChannel", state.channel))));
    try {
      const frame = parseModbusHex($("inModbus").value);
      state.modbusHex = modbusToHex(frame);
      $("inModbus").value = state.modbusHex;
    } catch (_) {}
    rebuildProfile();
  }

  function fillInputs() {
    $("inCycle").value = state.cycleMin;
    $("inMeasure").value = state.measure;
    $("chkMeasure").checked = state.measureOn;
    $("inBolts").value = state.bolts;
    $("inTemp").textContent = String(state.temp);
    $("inTarget").value = state.target;
    $("inHigh").value = state.high;
    $("inLow").value = state.low;
    $("inLang").value = state.lang;
    $("inResL").value = state.resL;
    $("inResM").value = state.resM;
    $("inResH").value = state.resH;
    $("inBubble").value = state.bubble;
    $("inZeroRot").value = state.zeroRot;
    $("inHeader").value = state.headerScale;
    $("inBoltRot").value = state.boltRot;
    $("inPort").value = state.portName;
    $("inBaud").value = state.baud;
    $("inVZero").value = state.vZero;
    $("inChannel").value = String(state.channel);
    $("inModbus").value = state.modbusHex;
  }

  function setStatus(text, kind) {
    state.status = text;
    ["statusProcess", "statusMore", "statusDisplay"].forEach((id) => {
      const el = $(id);
      if (!el) return;
      el.textContent = text;
      el.className = "status" + (kind ? " " + kind : "");
    });
  }

  function showScreen(name) {
    state.screen = name;
    ["process", "more", "display"].forEach((s) => {
      $("screen-" + s).classList.toggle("active", s === name);
    });
    refreshUi();
    if (name === "display") {
      drawDial();
      if (state.running) startAnimLoop();
    }
  }

  function alarmState(um) {
    if (!state.alarmOn) return "ok";
    if (state.high > 0 && um > state.high) return "hi";
    if (state.low !== 0 && um < state.low) return "lo";
    const dev = Math.abs(um - state.target);
    if (dev > state.resL) return "hi";
    if (dev > state.resM) return "mid";
    return "ok";
  }

  function refreshUi() {
    const t = state.thickness.toFixed(1);
    $("pRolls").textContent = state.rolls;
    $("mRolls").textContent = state.rolls;
    $("pPos").textContent = state.position;
    $("mPos").textContent = state.position;
    $("pThickBig").textContent = t;
    $("mThickBig").textContent = t;
    $("inThick").value = t;
    $("inTemp").textContent = Number(state.temp).toFixed(0);

    $("dHigh").textContent = Number(state.high).toFixed(1);
    $("dTarget").textContent = Number(state.target).toFixed(1);
    $("dLow").textContent = Number(state.low).toFixed(1);
    $("dProduct").textContent = state.product;
    $("dRolls").textContent = state.rolls;
    $("dPos").textContent = state.position;
    $("dMax").textContent = state.maxUm.toFixed(1);
    $("dAvg").textContent = state.avgUm.toFixed(1);
    $("dMin").textContent = state.minUm.toFixed(1);
    $("dSigma").textContent = state.sigma2.toFixed(1);
    $("dTemp").textContent = Number(state.temp).toFixed(1);
    $("dThickBox").textContent = (state.shownUm || state.thickness).toFixed(1);
    const box = $("dThickBox");
    box.classList.remove("hi", "lo");
    const a = alarmState(state.thickness);
    if (a === "hi") box.classList.add("hi");
    if (a === "lo") box.classList.add("lo");
    $("dBubble").classList.toggle("off", !state.running);

    $("btnProcessMain").textContent = state.running ? "Running..." : "Process";
    $("btnProcessMain").classList.toggle("running", state.running);
    $("btnProcessMore").textContent = state.running ? "Running..." : "Process";
    $("btnProcessMore").classList.toggle("running", state.running);
    $("btnAlarmToggle").classList.toggle("on", state.alarmOn);
    $("btnAlarmToggle").setAttribute("aria-pressed", String(state.alarmOn));
    $("btnReverse").textContent = state.reverse ? "Reverse ON" : "Reverse";
    $("btnConnect").classList.toggle("ok", state.live);
    $("btnConnect").textContent = state.live
      ? state.portName + " live"
      : "Connect " + state.portName;
  }

  function demoThickness(bolt1) {
    const t = state.target;
    const wave =
      Math.sin(((bolt1 - 1) / state.bolts) * Math.PI * 2) * 2.2 +
      Math.sin(((bolt1 - 1) / state.bolts) * Math.PI * 6) * 0.8;
    const noise = (Math.random() - 0.5) * 0.4;
    return Math.max(0, +(t + wave + noise).toFixed(1));
  }

  function wrapBolt(bolt1, bolts) {
    let b = bolt1;
    while (b < 1) b += bolts;
    while (b > bolts) b -= bolts;
    return b;
  }

  function nextNeedleTarget(fromBolt, toBolt, bolts, reverse) {
    if (!fromBolt) return toBolt;
    if (reverse) {
      return toBolt > fromBolt ? toBolt - bolts : toBolt;
    }
    return toBolt < fromBolt ? toBolt + bolts : toBolt;
  }

  function startNeedleAnim(fromBolt, toBolt, fromUm, toUm, profileIndex, fromProfile) {
    state.animFromBolt = fromBolt || toBolt;
    state.animToBolt = nextNeedleTarget(fromBolt, toBolt, state.bolts, state.reverse);
    state.animFromUm = fromUm;
    state.animToUm = toUm;
    state.animBoltIndex = profileIndex;
    state.animFromProfile = fromProfile;
    state.animStart = performance.now();
    state.animDur = Math.max(80, pollIntervalMs());
    startAnimLoop();
  }

  function animProgress(now) {
    if (!state.animDur) return 1;
    return Math.max(0, Math.min(1, (now - state.animStart) / state.animDur));
  }

  function currentNeedleBolt(now) {
    if (!state.bolt) return 0;
    const t = state.running ? animProgress(now) : 1;
    const b = state.animFromBolt + (state.animToBolt - state.animFromBolt) * t;
    return wrapBolt(b, state.bolts);
  }

  function startAnimLoop() {
    if (state.rafId != null) return;
    const step = (now) => {
      state.rafId = null;
      const t = animProgress(now);
      state.needleBolt = currentNeedleBolt(now);
      state.shownUm = state.animFromUm + (state.animToUm - state.animFromUm) * t;
      if (state.animBoltIndex >= 0 && state.profile.length) {
        state.profile[state.animBoltIndex] =
          state.animFromProfile + (state.animToUm - state.animFromProfile) * t;
      }
      if (state.screen === "display") {
        $("dThickBox").textContent = state.shownUm.toFixed(1);
        drawDial();
      }
      if (state.running && t < 1) state.rafId = requestAnimationFrame(step);
    };
    state.rafId = requestAnimationFrame(step);
  }

  function stopAnimLoop() {
    if (state.rafId != null) {
      cancelAnimationFrame(state.rafId);
      state.rafId = null;
    }
  }

  function pushSample(microns) {
    const prevBolt = state.bolt;
    const prevUm = state.shownUm || state.thickness || microns;
    state.thickness = microns;
    state.position += 1;
    const bolts = state.bolts;
    let idx;
    if (state.reverse) {
      idx = (bolts - ((state.position - 1) % bolts)) % bolts;
    } else {
      idx = (state.position - 1) % bolts;
    }
    const offset = ((state.zeroRot - 1) % bolts + bolts) % bolts;
    idx = (idx + offset) % bolts;
    state.bolt = idx + 1;
    const fromProfile = state.profile[idx] != null ? state.profile[idx] : microns;
    startNeedleAnim(prevBolt, state.bolt, prevUm, microns, idx, fromProfile);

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
      let v = state.sumSqUm / state.sampleCount - mean * mean;
      if (v < 0) v = 0;
      state.sigma2 = +(2 * Math.sqrt(v)).toFixed(1);
    }
    refreshUi();
    if (state.screen === "display") drawDial();
  }

  function boltAngle(bolt1, bolts) {
    return (2 * Math.PI * (bolt1 - 1)) / bolts - Math.PI / 2;
  }

  function drawDial() {
    const canvas = $("dialCanvas");
    const ctx = canvas.getContext("2d");
    const W = canvas.width;
    const H = canvas.height;
    const bolts = state.bolts;
    const target = Math.max(0.1, state.target);
    ctx.clearRect(0, 0, W, H);
    ctx.fillStyle = "#15202b";
    ctx.fillRect(0, 0, W, H);

    const cx = W / 2;
    const cy = H / 2 + 8;
    const outerR = Math.min(W, H) * 0.38;
    const labelR = outerR + 22;
    const baseR = outerR * 0.72;

    ctx.strokeStyle = "#d0d8e0";
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(cx, cy, outerR, 0, Math.PI * 2);
    ctx.stroke();

    ctx.strokeStyle = "rgba(180,210,230,0.7)";
    ctx.lineWidth = 1;
    for (const f of [0.25, 0.5, 0.75, 1]) {
      ctx.beginPath();
      ctx.arc(cx, cy, baseR * f, 0, Math.PI * 2);
      ctx.stroke();
    }

    for (let b = 1; b <= bolts; b++) {
      const um = state.profile[b - 1] ?? target;
      const a = alarmState(um);
      let color = "#3c3";
      if (a === "hi") color = "#f22";
      else if (a === "lo" || a === "mid") color = "#fc0";
      const start = -Math.PI / 2 + ((b - 1) * 2 * Math.PI) / bolts;
      const end = start + (2 * Math.PI) / bolts;
      ctx.strokeStyle = color;
      ctx.lineWidth = 8;
      ctx.beginPath();
      ctx.arc(cx, cy, outerR, start, end);
      ctx.stroke();
    }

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
      ctx.fillText(String(b), cx + labelR * Math.cos(ang) - 8, cy + labelR * Math.sin(ang) + 4);
    }

    ctx.strokeStyle = "#3f3";
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(cx, cy, baseR, 0, Math.PI * 2);
    ctx.stroke();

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
    ctx.fillStyle = "rgba(40,180,80,0.25)";
    ctx.fill();
    ctx.strokeStyle = "#6f6";
    ctx.lineWidth = 3;
    ctx.stroke();

    if (state.bolt >= 1) {
      const needle = state.needleBolt || state.bolt;
      const nAng = boltAngle(needle, bolts);
      const nx = cx + (outerR - 6) * Math.cos(nAng);
      const ny = cy + (outerR - 6) * Math.sin(nAng);
      ctx.strokeStyle = "#eee";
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
    ctx.fillStyle = "#3f3";
    ctx.beginPath();
    ctx.arc(cx, cy, 5, 0, Math.PI * 2);
    ctx.fill();
  }

  function pollIntervalMs() {
    const bolts = Math.max(1, state.bolts);
    return Math.max(100, (state.cycleMin * 60 * 1000) / bolts);
  }

  function cycleHint() {
    const sec = pollIntervalMs() / 1000;
    return `Cycle ${state.cycleMin} min / ${state.bolts} bolts = ${sec.toFixed(1)} s per bolt`;
  }

  function recipeObject() {
    return {
      cycleMin: state.cycleMin,
      measure: state.measure,
      measureOn: state.measureOn ? "1" : "0",
      bolts: state.bolts,
      temp: state.temp,
      target: state.target,
      high: state.high,
      low: state.low,
      lang: state.lang,
      resL: state.resL,
      resM: state.resM,
      resH: state.resH,
      product: state.product,
      rolls: state.rolls,
      alarmOn: state.alarmOn ? "1" : "0",
      bubble: state.bubble,
      reverse: state.reverse ? "1" : "0",
      zeroRot: state.zeroRot,
      scale: state.headerScale,
      boltRot: state.boltRot,
      port: state.portName,
      baud: state.baud,
      channel: state.channel,
      modbus: state.modbusHex,
      vzero: state.vZero,
    };
  }

  function saveParams() {
    readInputs();
    try {
      localStorage.setItem(STORE_KEY, JSON.stringify(recipeObject()));
      setStatus("Saved. " + cycleHint(), "live");
    } catch (err) {
      setStatus("Save failed: " + err.message, "err");
    }
    refreshUi();
    if (state.running) startTimer(false);
    if (state.screen === "display") drawDial();
  }

  function applyLiveParams() {
    readInputs();
    refreshUi();
    if (state.running) startTimer(false);
    if (state.screen === "display") drawDial();
  }

  async function readExact(n, timeoutMs) {
    const start = Date.now();
    while (state.rx.length < n) {
      if (!state.reader) throw new Error("Serial closed");
      const remain = timeoutMs - (Date.now() - start);
      if (remain <= 0) return null;
      const chunk = await Promise.race([
        state.reader.read(),
        new Promise((resolve) => setTimeout(() => resolve({ timeout: true }), remain)),
      ]);
      if (chunk && chunk.timeout) return null;
      if (chunk.done) throw new Error("Serial ended");
      if (chunk.value) {
        for (let i = 0; i < chunk.value.length; i++) state.rx.push(chunk.value[i]);
      }
    }
    return state.rx.splice(0, n);
  }

  async function liveSample() {
    if (!state.writer || !state.reader) return;
    state.rx.length = 0;
    const frame = parseModbusHex(state.modbusHex);
    await state.writer.write(frame);
    const buf = await readExact(21, 400);
    if (!buf) {
      setStatus(state.portName + ": no reply (check wiring / " + state.baud + ")", "err");
      return;
    }
    const off = 3 + state.channel * 2;
    const raw = (buf[off] << 8) | buf[off + 1];
    const volts = ((raw - 32768) / 32768) * 10;
    const scale = state.headerScale > 0 ? state.headerScale : 100;
    const microns = Math.max(0, (volts - state.vZero) * scale);
    state.volts = volts;
    pushSample(+microns.toFixed(2));
    setStatus(
      `${state.portName} live  Ch${state.channel}  ${microns.toFixed(1)} µm  ${volts.toFixed(4)} V  bolt ${state.bolt}/${state.bolts}  ${cycleHint()}`,
      "live"
    );
  }

  async function tick() {
    if (!state.running || !state.measureOn) return;
    try {
      if (state.live) await liveSample();
      else {
        const nextBolt = (state.position % state.bolts) + 1;
        pushSample(demoThickness(nextBolt));
        setStatus(`Demo scan  bolt ${state.bolt}/${state.bolts}  ${state.thickness.toFixed(1)} µm  ${cycleHint()}`, "live");
      }
    } catch (err) {
      setStatus("Scan error: " + err.message, "err");
    }
  }

  function startTimer(immediate) {
    stopTimer();
    const loop = async () => {
      if (!state.running) return;
      await tick();
      if (state.running) state.timerId = setTimeout(loop, pollIntervalMs());
    };
    state.timerId = setTimeout(loop, immediate === false ? pollIntervalMs() : 0);
  }

  function stopTimer() {
    if (state.timerId != null) {
      clearTimeout(state.timerId);
      state.timerId = null;
    }
  }

  async function closeSerial() {
    try {
      if (state.reader) {
        await state.reader.cancel();
        state.reader.releaseLock();
      }
    } catch (_) {}
    try {
      if (state.writer) state.writer.releaseLock();
    } catch (_) {}
    try {
      if (state.port) await state.port.close();
    } catch (_) {}
    state.reader = null;
    state.writer = null;
    state.port = null;
    state.live = false;
  }

  async function connectSerial() {
    readInputs();
    if (!navigator.serial) {
      setStatus("Web Serial needs Chrome or Edge", "err");
      alert("Live COM needs Google Chrome or Microsoft Edge.\nDemo Process still works.");
      return;
    }
    try {
      parseModbusHex(state.modbusHex);
    } catch (err) {
      setStatus("Bad Modbus request: " + err.message, "err");
      return;
    }
    if (state.live) await closeSerial();
    try {
      setStatus("Pick " + state.portName + " in the browser list…");
      const port = await navigator.serial.requestPort();
      await port.open({
        baudRate: state.baud,
        dataBits: 8,
        stopBits: 1,
        parity: "none",
        bufferSize: 255,
      });
      try {
        await port.setSignals({ dataTerminalReady: true, requestToSend: true });
      } catch (_) {}
      state.port = port;
      state.reader = port.readable.getReader();
      state.writer = port.writable.getWriter();
      state.live = true;
      state.demo = false;
      setStatus(
        state.portName + " connected @ " + state.baud + " — click Process to scan",
        "live"
      );
      refreshUi();
    } catch (err) {
      setStatus("COM connect cancelled or failed: " + err.message, "err");
    }
  }

  function toggleProcess() {
    readInputs();
    if (!state.running) {
      state.running = true;
      if (!state.live) {
        state.demo = true;
        setStatus("Demo mode — " + cycleHint(), "live");
      } else {
        setStatus(state.portName + " scanning… " + cycleHint(), "live");
      }
      startTimer(true);
    } else {
      state.running = false;
      stopTimer();
      stopAnimLoop();
      state.needleBolt = state.bolt;
      state.shownUm = state.thickness;
      setStatus(state.live ? state.portName + " paused" : "Paused");
    }
    refreshUi();
    if (state.screen === "display") drawDial();
  }

  // Init
  rebuildProfile();
  fillInputs();
  refreshUi();
  setStatus("Ready — " + cycleHint() + ". Connect COM or Process. Save keeps params.");

  $("btnConnect").addEventListener("click", connectSerial);
  $("btnSave").addEventListener("click", saveParams);
  $("btnProcessMain").addEventListener("click", toggleProcess);
  $("btnProcessMore").addEventListener("click", toggleProcess);
  $("btnMore").addEventListener("click", () => {
    applyLiveParams();
    showScreen("more");
  });
  $("btnBack").addEventListener("click", () => {
    applyLiveParams();
    showScreen("process");
  });
  document.querySelectorAll(".nav-display").forEach((b) =>
    b.addEventListener("click", () => {
      applyLiveParams();
      showScreen("display");
    })
  );
  $("btnDispProcess").addEventListener("click", () => showScreen("process"));
  $("btnAlarmToggle").addEventListener("click", () => {
    state.alarmOn = !state.alarmOn;
    refreshUi();
    if (state.screen === "display") drawDial();
  });
  $("btnReverse").addEventListener("click", () => {
    state.reverse = !state.reverse;
    refreshUi();
  });
  $("btnRollPlus").addEventListener("click", () => {
    state.rolls += 1;
    refreshUi();
  });
  $("btnRollMinus").addEventListener("click", () => {
    state.rolls = Math.max(0, state.rolls - 1);
    refreshUi();
  });
  $("btnRollReset").addEventListener("click", () => {
    state.rolls = 0;
    refreshUi();
  });
  document.querySelectorAll(".nav-min").forEach((b) =>
    b.addEventListener("click", () => document.body.classList.add("minimized"))
  );
  document.body.addEventListener("click", (e) => {
    if (document.body.classList.contains("minimized") && e.target === document.body) {
      document.body.classList.remove("minimized");
    }
  });
  document.querySelectorAll(".nav-exit").forEach((b) =>
    b.addEventListener("click", () => {
      stopTimer();
      stopAnimLoop();
      state.running = false;
      closeSerial();
      window.close();
      setStatus("Close this browser tab to exit");
    })
  );
  $("btnFull").addEventListener("click", () => {
    const el = document.documentElement;
    if (!document.fullscreenElement) el.requestFullscreen?.();
    else document.exitFullscreen?.();
  });

  ["inCycle", "inMeasure", "inBolts", "inTarget", "inHigh", "inLow", "inResL", "inResM", "inResH", "inZeroRot", "inHeader", "inBoltRot", "inPort", "inBaud", "inVZero", "inChannel", "inModbus", "inLang", "inBubble"].forEach(
    (id) => $(id).addEventListener("change", applyLiveParams)
  );
  $("chkMeasure").addEventListener("change", applyLiveParams);
})();
