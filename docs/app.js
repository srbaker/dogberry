// Dogberry — client-side search/browse over the generated index.
// Reads window.DOGBERRY_DATA (from data.js), so it works over file:// with no
// fetch/CORS. The detail panel loads the fuller packages/<Name>.json when it can,
// and falls back to the summary record otherwise.
(function () {
  "use strict";

  var PACKAGES = (window.DOGBERRY_DATA || []).slice();
  var activeKeyword = null;

  var els = {
    search: document.getElementById("search"),
    chips: document.getElementById("keyword-chips"),
    count: document.getElementById("result-count"),
    grid: document.getElementById("grid"),
    empty: document.getElementById("empty"),
    panel: document.getElementById("panel"),
    panelBody: document.getElementById("panel-body"),
    panelClose: document.getElementById("panel-close"),
    backdrop: document.getElementById("panel-backdrop")
  };

  function text(v) { return v == null ? "" : String(v); }

  function esc(v) {
    return text(v).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  // --- Keyword chips (top N by frequency) ---
  function buildChips() {
    var counts = {};
    PACKAGES.forEach(function (p) {
      (p.keywords || []).forEach(function (k) {
        counts[k] = (counts[k] || 0) + 1;
      });
    });
    var keywords = Object.keys(counts).sort(function (a, b) {
      return counts[b] - counts[a] || a.localeCompare(b);
    }).slice(0, 12);

    els.chips.innerHTML = "";
    keywords.forEach(function (k) {
      var chip = document.createElement("button");
      chip.className = "chip";
      chip.type = "button";
      chip.textContent = k;
      chip.setAttribute("aria-pressed", "false");
      chip.addEventListener("click", function () {
        activeKeyword = (activeKeyword === k) ? null : k;
        syncChips();
        render();
      });
      els.chips.appendChild(chip);
    });
  }

  function syncChips() {
    Array.prototype.forEach.call(els.chips.children, function (chip) {
      chip.setAttribute("aria-pressed", chip.textContent === activeKeyword ? "true" : "false");
    });
  }

  // --- Filtering ---
  function matches(pkg, query) {
    if (activeKeyword && (pkg.keywords || []).indexOf(activeKeyword) === -1) return false;
    if (!query) return true;
    var hay = [pkg.name, pkg.description, pkg.author, pkg.license, pkg.version]
      .concat(pkg.keywords || [])
      .join(" ")
      .toLowerCase();
    return hay.indexOf(query) !== -1;
  }

  function render() {
    var query = els.search.value.trim().toLowerCase();
    var results = PACKAGES.filter(function (p) { return matches(p, query); });

    els.count.textContent = results.length + (results.length === 1 ? " package" : " packages");
    els.empty.hidden = results.length !== 0;

    els.grid.innerHTML = "";
    results.forEach(function (pkg) {
      els.grid.appendChild(card(pkg));
    });
  }

  function card(pkg) {
    var el = document.createElement("button");
    el.className = "card";
    el.type = "button";
    var keywords = (pkg.keywords || []).map(function (k) {
      return '<span class="kw">' + esc(k) + "</span>";
    }).join("");
    el.innerHTML =
      '<div class="card-top">' +
        '<span class="card-name">' + esc(pkg.name) + "</span>" +
        '<span class="card-version">' + esc(pkg.version) + "</span>" +
      "</div>" +
      '<p class="card-desc">' + esc(pkg.description) + "</p>" +
      (keywords ? '<div class="card-keywords">' + keywords + "</div>" : "") +
      '<div class="card-meta">' +
        (pkg.author ? "<span>" + esc(pkg.author) + "</span>" : "") +
        (pkg.license ? "<span>" + esc(pkg.license) + "</span>" : "") +
      "</div>";
    el.addEventListener("click", function () { openPanel(pkg); });
    return el;
  }

  // --- Detail panel ---
  function openPanel(summary) {
    renderPanel(summary);
    showPanel();
    // Try to enrich with the full detail record.
    fetchDetail(summary.name).then(function (detail) {
      if (detail) renderPanel(detail);
    });
  }

  function fetchDetail(name) {
    if (typeof fetch !== "function") return Promise.resolve(null);
    return fetch("packages/" + encodeURIComponent(name) + ".json")
      .then(function (r) { return r.ok ? r.json() : null; })
      .catch(function () { return null; });
  }

  function row(term, value) {
    if (!value) return "";
    return "<dt>" + esc(term) + "</dt><dd>" + value + "</dd>";
  }

  function link(url) {
    return '<a href="' + esc(url) + '" rel="noopener">' + esc(url) + "</a>";
  }

  function renderPanel(pkg) {
    var git = text(pkg.gitUrl || pkg.repository);
    var rows =
      row("Version", esc(pkg.version)) +
      row("Author", esc(pkg.author) + (pkg.authorEmail ? " &lt;" + esc(pkg.authorEmail) + "&gt;" : "")) +
      row("License", esc(pkg.license)) +
      row("Keywords", (pkg.keywords || []).map(esc).join(", ")) +
      row("Homepage", pkg.homepage ? link(pkg.homepage) : "") +
      row("Documentation", pkg.documentation ? link(pkg.documentation) : "");

    els.panelBody.innerHTML =
      '<h2 id="panel-name">' + esc(pkg.name) +
        (pkg.deprecated ? ' <span class="deprecated-badge">deprecated</span>' : "") +
      "</h2>" +
      '<p class="panel-version">' + esc(pkg.version) + "</p>" +
      '<p class="panel-desc">' + esc(pkg.description) + "</p>" +
      "<dl>" + rows + "</dl>" +
      (git
        ? '<div class="git-row"><code>git clone ' + esc(git) + '</code>' +
          '<button class="copy-btn" type="button" data-copy="git clone ' + esc(git) + '">Copy</button></div>'
        : "") +
      '<p class="formats">Metadata: ' +
        '<a href="packages/' + encodeURIComponent(pkg.name) + '.ston">STON</a> · ' +
        '<a href="packages/' + encodeURIComponent(pkg.name) + '.json">JSON</a></p>';

    var copyBtn = els.panelBody.querySelector(".copy-btn");
    if (copyBtn) {
      copyBtn.addEventListener("click", function () {
        var value = copyBtn.getAttribute("data-copy");
        if (navigator.clipboard) {
          navigator.clipboard.writeText(value).then(function () {
            copyBtn.textContent = "Copied";
            setTimeout(function () { copyBtn.textContent = "Copy"; }, 1200);
          });
        }
      });
    }
  }

  function showPanel() {
    els.panel.hidden = false;
    els.backdrop.hidden = false;
    els.panelClose.focus();
  }

  function closePanel() {
    els.panel.hidden = true;
    els.backdrop.hidden = true;
  }

  // --- Wire up ---
  els.search.addEventListener("input", render);
  els.panelClose.addEventListener("click", closePanel);
  els.backdrop.addEventListener("click", closePanel);
  document.addEventListener("keydown", function (e) {
    if (e.key === "Escape" && !els.panel.hidden) closePanel();
  });

  buildChips();
  render();
})();
