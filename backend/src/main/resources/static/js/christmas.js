(function () {
  var toastEl = document.getElementById("toast");
  var toastTimer;
  function toast(msg) {
    toastEl.textContent = msg;
    toastEl.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      toastEl.classList.remove("show");
    }, 3200);
  }

  /* ---- String lights ---- */
  var lights = document.getElementById("lights");
  var count = Math.max(8, Math.floor(window.innerWidth / 48));
  for (var i = 0; i < count; i++) {
    var b = document.createElement("span");
    b.className = "bulb c" + (i % 4);
    b.style.animationDelay = ((i * 0.3) % 2) + "s";
    lights.appendChild(b);
  }
  lights.addEventListener("click", function (e) {
    if (!e.target.classList.contains("bulb")) return;
    var warm = lights.classList.toggle("warm");
    toast(warm ? "Warm white mode ✨" : "Party colours are back 🌈");
  });

  /* ---- Snow ---- */
  var canvas = document.getElementById("snow");
  var ctx = canvas.getContext("2d");
  var flakes = [];
  var speed = 1;
  var baseCount = 110;
  var reduceMotion = window.matchMedia(
    "(prefers-reduced-motion: reduce)",
  ).matches;

  function resize() {
    canvas.width = window.innerWidth;
    canvas.height = window.innerHeight;
  }
  window.addEventListener("resize", resize);
  resize();

  function makeFlake() {
    return {
      x: Math.random() * canvas.width,
      y: Math.random() * canvas.height,
      r: Math.random() * 2.6 + 1,
      s: Math.random() * 1 + 0.5,
      a: Math.random() * Math.PI * 2,
    };
  }
  for (var f = 0; f < baseCount; f++) flakes.push(makeFlake());

  function tick() {
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.fillStyle = "rgba(255, 255, 255, 0.85)";
    ctx.beginPath();
    for (var k = 0; k < flakes.length; k++) {
      var p = flakes[k];
      ctx.moveTo(p.x + p.r, p.y);
      ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2);
      p.a += 0.01;
      p.y += p.s * speed;
      p.x += Math.sin(p.a) * 0.6 * speed;
      if (p.y > canvas.height + 5) {
        p.y = -5;
        p.x = Math.random() * canvas.width;
      }
      if (p.x > canvas.width + 5) p.x = -5;
      if (p.x < -5) p.x = canvas.width + 5;
    }
    ctx.fill();
    requestAnimationFrame(tick);
  }
  if (!reduceMotion) tick();

  function blizzard() {
    speed = 3;
    for (var n = 0; n < 300; n++) flakes.push(makeFlake());
    toast("❄️ BLIZZARD! ❄️");
    setTimeout(function () {
      flakes.length = baseCount;
      speed = 1;
    }, 8000);
  }

  /* ---- Easter egg 1: click the tree 5 times ---- */
  var tree = document.getElementById("tree");
  var treeClicks = 0,
    treeTimer;
  tree.addEventListener("click", function () {
    tree.classList.remove("wiggle");
    void tree.offsetWidth;
    tree.classList.add("wiggle");
    treeClicks++;
    clearTimeout(treeTimer);
    treeTimer = setTimeout(function () {
      treeClicks = 0;
    }, 2000);
    if (treeClicks >= 5) {
      treeClicks = 0;
      var s = document.createElement("div");
      s.className = "sleigh";
      s.textContent = "🛷🦌🦌";
      s.addEventListener("animationend", function () {
        s.remove();
      });
      document.body.appendChild(s);
      toast("🎅 Ho ho ho! Merry Christmas!");
    }
  });

  /* ---- Easter egg 2: Konami code => blizzard ---- */
  var seq = [
    "ArrowUp",
    "ArrowUp",
    "ArrowDown",
    "ArrowDown",
    "ArrowLeft",
    "ArrowRight",
    "ArrowLeft",
    "ArrowRight",
    "b",
    "a",
  ];
  var pos = 0;
  document.addEventListener("keydown", function (e) {
    var key = e.key.length === 1 ? e.key.toLowerCase() : e.key;
    if (key === seq[pos]) {
      pos++;
    } else {
      pos = key === seq[0] ? 1 : 0;
    }
    if (pos === seq.length) {
      pos = 0;
      blizzard();
    }
  });

  /* ---- Easter egg 3: special usernames ---- */
  var card = document.getElementById("card");
  var isRegister = card.dataset.page === "register";
  var lastName = "";
  document.getElementById("username").addEventListener("input", function (e) {
    var v = e.target.value.trim().toLowerCase();
    var isSanta = v === "santa";
    var isGrinch = v === "grinch";
    card.classList.toggle("santa", isSanta);
    card.classList.toggle("grinch", isGrinch);
    if (v !== lastName) {
      if (isGrinch) toast("Bah, humbug! 💚");
      if (isSanta && isRegister)
        toast("Santa already lives at the North Pole 🎅");
    }
    lastName = v;
  });

  /* ---- Countdown + Easter egg 4: click it for a joke ---- */
  var cd = document.getElementById("countdown");
  var now = new Date();
  var today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  var xmas = new Date(now.getFullYear(), 11, 25);
  var days = Math.round((xmas - today) / 86400000);
  if (days < 0) {
    xmas = new Date(now.getFullYear() + 1, 11, 25);
    days = Math.round((xmas - today) / 86400000);
  }
  if (days === 0) {
    cd.textContent = "🎁 Merry Christmas!";
  } else if (days === 1) {
    cd.textContent = "🎁 1 sleep until Christmas";
  } else {
    cd.textContent = "🎁 " + days + " sleeps until Christmas";
  }

  var jokes = [
    "What do you call Santa's helpers? Subordinate clauses. 🎅",
    "What's a snowman's favourite breakfast? Frosted Flakes. ❄️",
    "What do snowmen wear on their heads? Ice caps. 🧊",
  ];
  cd.addEventListener("click", function () {
    toast(jokes[Math.floor(Math.random() * jokes.length)]);
  });

  /* ---- Easter egg 5: a hint for curious developers ---- */
  console.log(
    "%c🎄 There are 5 hidden surprises on this page. Happy holidays!",
    "color:#c8102e;font-size:14px;font-weight:bold;",
  );
})();
