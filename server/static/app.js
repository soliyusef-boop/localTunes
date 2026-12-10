(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);

  // Health & IPA byte-size hydration
  fetch("/api/health")
    .then((r) => r.json())
    .then((info) => {
      const status = $("engineStatus");
      if (status) {
        status.textContent = info.ffmpeg
          ? `FFmpeg + yt-dlp ${info.ytdlp}`
          : "FFmpeg missing";
      }
      const sizeEl = $("ipaSizeLabel");
      if (sizeEl && info.ipaAvailable && info.ipaSizeBytes > 0) {
        const mb = (info.ipaSizeBytes / (1024 * 1024)).toFixed(1);
        sizeEl.textContent = `(${mb} MB)`;
      } else if (sizeEl && !info.ipaAvailable) {
        sizeEl.textContent = "(Building…)";
      }
    })
    .catch(() => {
      const status = $("engineStatus");
      if (status) status.textContent = "Offline";
    });

  // Segmented tabs
  const tabs = document.querySelectorAll('[role="tab"]');
  const panels = document.querySelectorAll('[role="tabpanel"]');
  tabs.forEach((tab) => {
    tab.addEventListener("click", () => {
      const target = tab.dataset.panel;
      tabs.forEach((t) => t.setAttribute("aria-selected", String(t === tab)));
      panels.forEach((p) => {
        p.hidden = p.id !== `panel-${target}`;
      });
    });
  });

  // Copy Bridge Command
  const copyBtn = $("copyBridgeBtn");
  if (copyBtn) {
    copyBtn.addEventListener("click", async () => {
      const text = $("bridgeCmd")?.textContent || "";
      try {
        await navigator.clipboard.writeText(text);
        copyBtn.textContent = "Copied";
        setTimeout(() => { copyBtn.textContent = "Copy"; }, 1600);
      } catch {
        copyBtn.textContent = "Select";
      }
    });
  }

  // Media -> MP3 Converter
  const mediaInput = $("mediaFile");
  const dropzone = document.querySelector(".dropzone");
  const convForm = $("convertForm");
  let convBlobURL = null;

  if (mediaInput) {
    mediaInput.addEventListener("change", () => {
      const f = mediaInput.files && mediaInput.files[0];
      if (!f) return;
      $("dropTitle").textContent = f.name;
      $("dropSub").textContent = `${(f.size / (1024 * 1024)).toFixed(2)} MB ready`;
      if (!$("convTitle").value) {
        $("convTitle").value = f.name.replace(/\.[^.]+$/, "");
      }
    });
  }

  if (dropzone) {
    ["dragenter", "dragover"].forEach((ev) =>
      dropzone.addEventListener(ev, (e) => {
        e.preventDefault();
        dropzone.classList.add("dropzone--active");
      })
    );
    ["dragleave", "drop"].forEach((ev) =>
      dropzone.addEventListener(ev, () => dropzone.classList.remove("dropzone--active"))
    );
  }

  if (convForm) {
    convForm.addEventListener("submit", async (e) => {
      e.preventDefault();
      const f = mediaInput?.files?.[0];
      if (!f) return;

      const btn = $("convertSubmitBtn");
      const fb = $("convertFeedback");
      btn.disabled = true;
      fb.textContent = "Encoding tagged MP3…";

      try {
        const fd = new FormData(convForm);
        const res = await fetch("/api/convert", { method: "POST", body: fd });
        if (!res.ok) {
          const err = await res.json().catch(() => ({ detail: `HTTP ${res.status}` }));
          throw new Error(err.detail || "Conversion failed");
        }
        const blob = await res.blob();
        if (convBlobURL) URL.revokeObjectURL(convBlobURL);
        convBlobURL = URL.createObjectURL(blob);

        const title = $("convTitle").value || f.name.replace(/\.[^.]+$/, "");
        const artist = $("convArtist").value || "Unknown Artist";
        const fname = `${artist} - ${title}.mp3`;

        $("convOutName").textContent = fname;
        $("convOutMeta").textContent = `${(blob.size / (1024 * 1024)).toFixed(2)} MB · ID3v2.3`;
        const dl = $("convDownloadLink");
        dl.href = convBlobURL;
        dl.download = fname;
        $("convAudioPreview").src = convBlobURL;
        $("convertResult").hidden = false;
        fb.textContent = "Ready.";
      } catch (err) {
        fb.textContent = err.message;
      } finally {
        btn.disabled = false;
      }
    });
  }

  // yt-dlp Mobile Search & Extraction
  const ytForm = $("ytForm");
  let ytBlobURL = null;

  function looksLikeURL(s) {
    return /^https?:\/\//i.test(s) || /youtu\.be|youtube\.com/i.test(s);
  }

  async function extractYouTubeMP3(queryOrUrl, title = "", artist = "") {
    const fb = $("ytFeedback");
    const btn = $("ytGoBtn");
    btn.disabled = true;
    fb.textContent = "Extracting MP3 via yt-dlp & FFmpeg…";

    try {
      const res = await fetch("/api/yt/mp3", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          queryOrUrl,
          title,
          artist,
          quality: $("ytQuality").value,
        }),
      });
      if (!res.ok) {
        const err = await res.json().catch(() => ({ detail: `HTTP ${res.status}` }));
        throw new Error(err.detail || "Extraction failed");
      }
      const blob = await res.blob();
      if (ytBlobURL) URL.revokeObjectURL(ytBlobURL);
      ytBlobURL = URL.createObjectURL(blob);

      const t = decodeURIComponent(res.headers.get("X-Track-Title") || title || "YouTube Audio");
      const a = decodeURIComponent(res.headers.get("X-Track-Artist") || artist || "YouTube");
      const fname = `${a} - ${t}.mp3`;

      $("ytOutTitle").textContent = fname;
      $("ytOutMeta").textContent = `${(blob.size / (1024 * 1024)).toFixed(2)} MB · ID3v2.3`;
      const dl = $("ytDownloadLink");
      dl.href = ytBlobURL;
      dl.download = fname;
      $("ytAudioPreview").src = ytBlobURL;
      $("ytResultBox").hidden = false;
      fb.textContent = "MP3 ready.";
    } catch (err) {
      fb.textContent = err.message;
    } finally {
      btn.disabled = false;
    }
  }

  if (ytForm) {
    ytForm.addEventListener("submit", async (e) => {
      e.preventDefault();
      const q = ($("ytInput").value || "").trim();
      if (!q) return;

      if (looksLikeURL(q)) {
        await extractYouTubeMP3(q);
        return;
      }

      const btn = $("ytGoBtn");
      const fb = $("ytFeedback");
      const list = $("ytList");
      btn.disabled = true;
      fb.textContent = "Searching YouTube…";
      list.innerHTML = "";

      try {
        const res = await fetch(`/api/yt/search?q=${encodeURIComponent(q)}`);
        if (!res.ok) {
          const err = await res.json().catch(() => ({ detail: `HTTP ${res.status}` }));
          throw new Error(err.detail || "Search failed");
        }
        const data = await res.json();
        const items = data.items || [];
        if (!items.length) {
          fb.textContent = "No videos found for that query.";
          return;
        }
        fb.textContent = `${items.length} results — select any track to convert to MP3.`;

        items.forEach((item) => {
          const row = document.createElement("div");
          row.className = "yt-row";

          const img = document.createElement("img");
          img.src = item.thumbnail;
          img.alt = "";
          img.loading = "lazy";

          const info = document.createElement("div");
          info.className = "yt-row__info";
          const titleEl = document.createElement("p");
          titleEl.className = "yt-row__title";
          titleEl.textContent = item.title;
          const metaEl = document.createElement("p");
          metaEl.className = "yt-row__meta";
          metaEl.textContent = `${item.channel}${item.duration ? " · " + item.duration : ""}`;
          info.append(titleEl, metaEl);

          const dlBtn = document.createElement("button");
          dlBtn.type = "button";
          dlBtn.className = "btn btn--primary btn--sm";
          dlBtn.textContent = "MP3";
          dlBtn.setAttribute("aria-label", `Convert ${item.title} to MP3`);
          dlBtn.addEventListener("click", () => extractYouTubeMP3(item.url, item.title, item.channel));

          row.append(img, info, dlBtn);
          list.appendChild(row);
        });
      } catch (err) {
        fb.textContent = err.message;
      } finally {
        btn.disabled = false;
      }
    });
  }
})();
