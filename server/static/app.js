(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);

  // Hydrate engine status & live IPA byte size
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
        sizeEl.textContent = `${mb} MB`;
      }
    })
    .catch(() => {
      const status = $("engineStatus");
      if (status) status.textContent = "Offline";
    });

  // Animated Liquid Glass segmented tab switcher
  const tabs = document.querySelectorAll('[role="tab"]');
  const panels = document.querySelectorAll('[role="tabpanel"]');
  const tabThumb = $("tabThumb");

  tabs.forEach((tab) => {
    tab.addEventListener("click", () => {
      const target = tab.dataset.panel;
      const idx = Number(tab.dataset.index || "0");
      tabs.forEach((t) => t.setAttribute("aria-selected", String(t === tab)));
      panels.forEach((p) => {
        p.hidden = p.id !== `panel-${target}`;
      });
      if (tabThumb) {
        tabThumb.style.transform = `translateX(${idx * 100}%)`;
      }
    });
  });

  // Custom radio bitrate pills
  document.querySelectorAll(".pill-choice").forEach((btn) => {
    btn.addEventListener("click", () => {
      const targetId = btn.dataset.target;
      const val = btn.dataset.val;
      const hidden = $(targetId);
      if (hidden) hidden.value = val;
      const group = btn.closest('[role="radiogroup"]');
      if (group) {
        group.querySelectorAll(".pill-choice").forEach((b) => {
          b.setAttribute("aria-checked", String(b === btn));
        });
      }
    });
  });

  // Floating Liquid Glass Now-Playing Mini-Player
  const dock = $("playerDock");
  const audio = $("hiddenAudio");
  const playBtn = $("playerPlayBtn");
  const playIcon = $("playIcon");
  const pauseIcon = $("pauseIcon");
  const scrub = $("playerScrub");
  const timeEl = $("playerTime");
  const titleEl = $("playerTitle");
  const saveLink = $("playerSaveLink");
  let activeBlobURL = null;

  function fmtTime(sec) {
    if (!Number.isFinite(sec) || sec < 0) return "0:00";
    const m = Math.floor(sec / 60);
    const s = Math.floor(sec % 60);
    return `${m}:${String(s).padStart(2, "0")}`;
  }

  function syncPlayState() {
    const playing = !audio.paused;
    playIcon.hidden = playing;
    pauseIcon.hidden = !playing;
    playBtn.setAttribute("aria-label", playing ? "Pause preview" : "Play preview");
  }

  function loadTrackInDock(blob, filename) {
    if (activeBlobURL) URL.revokeObjectURL(activeBlobURL);
    activeBlobURL = URL.createObjectURL(blob);
    audio.src = activeBlobURL;
    titleEl.textContent = filename;
    saveLink.href = activeBlobURL;
    saveLink.download = filename;
    scrub.value = "0";
    timeEl.textContent = "0:00 / 0:00";
    dock.hidden = false;
    document.body.classList.add("has-player");
    syncPlayState();
  }

  if (playBtn) {
    playBtn.addEventListener("click", () => {
      if (audio.paused) {
        audio.play().catch(() => {});
      } else {
        audio.pause();
      }
      syncPlayState();
    });
  }

  if (audio) {
    audio.addEventListener("loadedmetadata", () => {
      timeEl.textContent = `0:00 / ${fmtTime(audio.duration)}`;
    });
    audio.addEventListener("timeupdate", () => {
      if (audio.duration > 0) {
        scrub.value = String((audio.currentTime / audio.duration) * 100);
        timeEl.textContent = `${fmtTime(audio.currentTime)} / ${fmtTime(audio.duration)}`;
      }
    });
    audio.addEventListener("play", syncPlayState);
    audio.addEventListener("pause", syncPlayState);
    audio.addEventListener("ended", syncPlayState);
  }

  if (scrub) {
    scrub.addEventListener("input", () => {
      if (audio.duration > 0) {
        audio.currentTime = (Number(scrub.value) / 100) * audio.duration;
      }
    });
  }

  // Convert local audio/video -> MP3
  const mediaInput = $("mediaFile");
  const dropzone = $("dropzone");
  const disc = $("platterDisc");
  const convForm = $("convertForm");

  if (mediaInput) {
    mediaInput.addEventListener("change", () => {
      const f = mediaInput.files && mediaInput.files[0];
      if (!f) return;
      $("dropTitle").textContent = f.name;
      $("dropSub").textContent = `${(f.size / (1024 * 1024)).toFixed(2)} MB selected`;
      disc?.classList.add("is-spinning");
      if (!$("convTitle").value) {
        $("convTitle").value = f.name.replace(/\.[^.]+$/, "");
      }
    });
  }

  if (dropzone) {
    ["dragenter", "dragover"].forEach((ev) =>
      dropzone.addEventListener(ev, (e) => {
        e.preventDefault();
        dropzone.classList.add("platter-drop--active");
      })
    );
    ["dragleave", "drop"].forEach((ev) =>
      dropzone.addEventListener(ev, () => dropzone.classList.remove("platter-drop--active"))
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
        const title = $("convTitle").value || f.name.replace(/\.[^.]+$/, "");
        const artist = $("convArtist").value || "Unknown Artist";
        const fname = `${artist} - ${title}.mp3`;
        loadTrackInDock(blob, fname);
        fb.textContent = `Ready (${(blob.size / (1024 * 1024)).toFixed(2)} MB)`;
      } catch (err) {
        fb.textContent = err.message;
      } finally {
        btn.disabled = false;
      }
    });
  }

  // yt-dlp Mobile Search & Extraction
  const ytForm = $("ytForm");

  function looksLikeURL(s) {
    return /^https?:\/\//i.test(s) || /youtu\.be|youtube\.com/i.test(s);
  }

  async function extractYouTubeMP3(queryOrUrl, title = "", artist = "") {
    const fb = $("ytFeedback");
    const btn = $("ytGoBtn");
    btn.disabled = true;
    fb.textContent = "Extracting MP3…";

    try {
      const res = await fetch("/api/yt/mp3", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          queryOrUrl,
          title,
          artist,
          quality: $("ytQualityValue").value,
        }),
      });
      if (!res.ok) {
        const err = await res.json().catch(() => ({ detail: `HTTP ${res.status}` }));
        throw new Error(err.detail || "Extraction failed");
      }
      const blob = await res.blob();
      const t = decodeURIComponent(res.headers.get("X-Track-Title") || title || "YouTube Audio");
      const a = decodeURIComponent(res.headers.get("X-Track-Artist") || artist || "YouTube");
      const fname = `${a} - ${t}.mp3`;
      loadTrackInDock(blob, fname);
      fb.textContent = `Ready (${(blob.size / (1024 * 1024)).toFixed(2)} MB)`;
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
          fb.textContent = "No videos found for that query";
          return;
        }
        fb.textContent = `${items.length} matches`;

        items.forEach((item) => {
          const row = document.createElement("div");
          row.className = "yt-row";

          const img = document.createElement("img");
          img.src = item.thumbnail;
          img.alt = "";

          const info = document.createElement("div");
          info.className = "yt-row__info";
          const titleNode = document.createElement("p");
          titleNode.className = "yt-row__title";
          titleNode.textContent = item.title;
          const metaNode = document.createElement("p");
          metaNode.className = "yt-row__meta";
          metaNode.textContent = item.duration ? `${item.channel} (${item.duration})` : item.channel;
          info.append(titleNode, metaNode);

          const dlBtn = document.createElement("button");
          dlBtn.type = "button";
          dlBtn.className = "btn btn--prominent btn--sm";
          dlBtn.textContent = "Get MP3";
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
