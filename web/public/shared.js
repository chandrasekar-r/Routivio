if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/sw.js").catch(() => {});
}

const shareParams = new URLSearchParams(location.search);
const sharedKind = shareParams.get("view");
const sharedID = shareParams.get("id");
const sharedPanel = document.querySelector("#shared-transit");

if (sharedPanel && sharedID && ["stop", "trip", "vehicle"].includes(sharedKind)) {
  sharedPanel.hidden = false;
  const title = sharedPanel.querySelector("h2");
  const details = sharedPanel.querySelector("ol");
  title.textContent = "Loading transit details…";
  const request = new URLSearchParams({ view: sharedKind, id: sharedID });
  fetch("/api/shared?" + request)
    .then(async response => {
      if (!response.ok) throw new Error("Unavailable");
      return response.json();
    })
    .then(data => {
      title.textContent = data.title;
      for (const row of data.rows) {
        const item = document.createElement("li");
        const time = row.time ? new Date(row.time) : null;
        const clock = time && Number.isFinite(time.getTime()) ? time.toLocaleTimeString([], {
          hour: "2-digit", minute: "2-digit"
        }) + " · " : "";
        item.textContent = clock + row.text + (row.cancelled ? " · Cancelled" : "");
        details.append(item);
      }
      if (!data.rows.length) details.append(Object.assign(document.createElement("li"), {
        textContent: "No upcoming information available"
      }));
      if (sharedKind === "vehicle" && data.position) {
        const link = sharedPanel.querySelector("a");
        link.href = "https://www.openstreetmap.org/?mlat=" + data.position.lat + "&mlon=" +
          data.position.lon + "#map=17/" + data.position.lat + "/" + data.position.lon;
        link.hidden = false;
      }
    })
    .catch(() => { title.textContent = "Shared transit details unavailable"; });
}
