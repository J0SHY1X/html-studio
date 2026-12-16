// Use the same stroke and view box for every tool, independent of installed fonts.
(() => {
  const paths = {
    sidebar: "M3 4h18v16H3zM9 4v16M6 8v1m0 3v1",
    new: "M14 3H5v18h14V8zM14 3v5h5M9 14h6m-3-3v6",
    folder: "M3 18V5h7l2 2h8v3M2 19l3-9h17l-3 9z",
    save: "M12 3v12m-5-5 5 5 5-5M4 14v6h16v-6",
    undo: "M9 4 3 10l6 6M3 10h11a7 7 0 0 1 7 7v2",
    redo: "m15 4 6 6-6 6m6-6H10a7 7 0 0 0-7 7v2",
    components: "M6 14H3V3h11v3M8 8h13v13H8zM11.5 14.5h6m-3-3v6",
    find: "M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0zm-2 5 6 6",
    comment: "M3 4h18v13H10l-5 4v-4H3zM7 9h10m-10 4h6",
    history: "M3 11a9 9 0 1 1 2 7M3 5v6h6M12 7v5l3 2",
    print: "M6 8V3h12v5M6 17H3V8h18v9h-3M6 14h12v7H6zM17 11h1",
    convert: "M3 10a9 9 0 0 1 16-3l2 3m0-6v6h-6m6 4a9 9 0 0 1-16 3l-2-3m0 6v-6h6",
    text: "M5 18 11 4h2l6 14M8 12h8",
    highlight: "m10 16-4-4L16 2l4 4zM7 13l-4 4h5l1-2",
    eraser: "m3 14 11-11 7 7-10 10H9zM8 9l8 8m-5 3h10",
    alignLeft: "M3 5h18M3 10h11M3 15h18M3 20h13",
    alignCenter: "M3 5h18M7 10h10M3 15h18M6 20h12",
    alignRight: "M3 5h18M10 10h11M3 15h18M8 20h13",
    alignFull: "M3 5h18M3 10h18M3 15h18M3 20h18",
    list: "M9 5h12M9 12h12M9 19h12M3 5h1M3 12h1M3 19h1",
    ordered: "M10 7h11M10 17h11M3 5l2-1v6M3 15c0-2 4-2 4 0l-4 5h4",
    outdent: "M3 4h18M10 9h11M10 15h11M3 20h18M6 9l-3 3 3 3",
    indent: "M3 4h18M10 9h11M10 15h11M3 20h18M3 9l3 3-3 3",
    link: "m10 14 4-4m-3-3 3-3a4 4 0 0 1 6 6l-3 3m-4 4-3 3a4 4 0 0 1-6-6l3-3",
    image: "M3 4h18v16H3zM3 17l5-5 4 4 4-5 5 5M10 8a1 1 0 1 1-2 0 1 1 0 0 1 2 0",
    more: "M3 12a9 9 0 1 0 18 0 9 9 0 0 0-18 0M8 12h.1M12 12h.1M16 12h.1",
    page: "M14 3H5v18h14V8zM14 3v5h5M9 12h6M9 16h4",
    table: "M3 4h18v16H3zM3 9h18M3 14h18M9 9v11M15 9v11",
    code: "m7 6-5 6 5 6m10-12 5 6-5 6M14 4l-4 16",
    edit: "M12 4H3v17h17v-9M8 16l1-4L19 2l3 3-10 10z",
    left: "m15 5-7 7 7 7",
    plus: "M4 12h16M12 4v16"
  };
  document.querySelectorAll("[data-icon]").forEach(node => {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("aria-hidden", "true");
    const path = document.createElementNS(svg.namespaceURI, "path");
    path.setAttribute("d", paths[node.dataset.icon]);
    svg.append(path);
    if (node.title && (!node.textContent.trim() || node.matches(".compact"))) {
      node.setAttribute("aria-label", node.title);
    }
    node.prepend(svg);
  });

  // Keep menus within the *window*, including when both side panels are open.
  const toolbar = document.querySelector(".design-toolbar");
  const menus = [...toolbar.querySelectorAll("details, .tool-group")];
  const trigger = menu => menu.firstElementChild;
  const isOpen = menu => menu.open || trigger(menu).getAttribute("aria-expanded") === "true";
  function closeExcept(keep) {
    for (const menu of menus) {
      if (menu === keep || !isOpen(menu)) continue;
      if (menu.matches("details")) menu.open = false;
      else trigger(menu).setAttribute("aria-expanded", "false");
    }
  }
  function place(menu) {
    closeExcept(menu);
    const panel = menu.lastElementChild;
    const anchor = trigger(menu).getBoundingClientRect();
    panel.style.left = Math.max(8, Math.min(anchor.left, innerWidth - panel.offsetWidth - 8)) + "px";
    panel.style.top = (anchor.bottom + 5) + "px";
    panel.style.maxHeight = (innerHeight - anchor.bottom - 14) + "px";
    panel.scrollTop = 0;
  }
  for (const menu of menus) {
    if (menu.matches("details")) {
      menu.addEventListener("toggle", () => { if (menu.open) place(menu); });
    } else {
      const toggle = trigger(menu);
      toggle.addEventListener("click", () => {
        toggle.setAttribute("aria-expanded", String(!isOpen(menu)));
        if (isOpen(menu)) place(menu);
      });
    }
  }
  document.addEventListener("pointerdown", event => closeExcept(event.target.closest("details, .tool-group")));
  toolbar.addEventListener("click", event => {
    if (event.target.closest("[data-command]")) closeExcept();
  });
  document.addEventListener("keydown", event => {
    const open = menus.find(isOpen);
    if (open && event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      closeExcept();
      trigger(open).focus();
    }
  });
  new ResizeObserver(() => closeExcept()).observe(toolbar);
  window.addEventListener("resize", () => closeExcept());
  // Color commands focus the editing iframe. Only a real pointer action there
  // should dismiss the menu, so a user can try several swatches in succession.
  const frame = document.querySelector("#design-frame");
  frame.addEventListener("load", () => {
    frame.contentDocument?.addEventListener("pointerdown", () => closeExcept(), true);
  });
})();
