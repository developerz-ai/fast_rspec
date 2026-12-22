# frozen_string_literal: true

module SimpleCov
  module Formatter
    class HTMLFormatter
      # The address says what is shown, so the back button and shared links work:
      #   #_Models opens a tab, #<file id> a file, #<file id>-L12 a line of it.
      SCRIPT = <<~'JS'
        const $ = (id) => document.getElementById(id);
        const all = (selector, root = document) => [...root.querySelectorAll(selector)];
        const [viewer, content, filter] = ["cboxContent", "content", "filter"].map($);
        const panels = all(".file_list_container"), tabs = all("[data-tab]");
        let tab = panels[0].id, scroll = 0;

        const TOKENS = /(#(?!\{).*)|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|\b(alias|and|begin|break|case|class|def|do|else|elsif|end|ensure|false|for|if|in|module|next|nil|not|or|raise|redo|rescue|retry|return|self|super|then|true|undef|unless|until|when|while|yield)\b(?![?!:])/g;
        const escape = (text) => text.replace(/[&<>]/g, (char) => `&#${char.charCodeAt(0)};`);
        const paint = (text) => {
          let html = "", last = 0;
          for (const match of text.matchAll(TOKENS)) {
            const kind = match[1] ? "comment" : match[2] ? "string" : "word";
            html += `${escape(text.slice(last, match.index))}<span class="${kind}">${escape(match[0])}</span>`;
            last = match.index + match[0].length;
          }
          return html + escape(text.slice(last));
        };

        const showTab = () => {
          panels.forEach((panel) => { panel.hidden = panel.id !== tab; });
          tabs.forEach((button) => button.setAttribute("aria-selected", button.dataset.tab === tab));
        };
        const showFile = (file, line) => {
          if (viewer.hidden) scroll = window.scrollY;
          all(".source_table", viewer).forEach((other) => { other.hidden = other !== file; });
          viewer.hidden = false;
          content.hidden = true;
          if (!file.dataset.painted) {
            all("code.ruby", file).forEach((code) => { code.innerHTML = paint(code.textContent); });
            file.dataset.painted = "1";
          }
          all("li.at", file).forEach((item) => item.classList.remove("at"));
          const target = line && file.querySelector("ol").children[line - 1];
          if (target) target.classList.add("at");
          target ? target.scrollIntoView({ block: "center" }) : window.scrollTo(0, 0);
        };
        const route = () => {
          const [, id, line] = location.hash.match(/^#([0-9a-f]{40})(?:-L(\d+))?$/) || [];
          const file = id && $(id);
          if (file) return showFile(file, line);
          const name = location.hash.slice(2);
          tab = panels.some((panel) => panel.id === name) ? name : tab;
          showTab();
          if (viewer.hidden) return;
          viewer.hidden = true;
          content.hidden = false;
          window.scrollTo(0, scroll);
        };
        const goTo = (name) => { location.hash = `_${name}`; route(); };

        const number = (row, column) => parseFloat(row.cells[column].textContent);
        const sort = (heading) => {
          const table = heading.closest("table"), body = table.tBodies[0], column = heading.cellIndex;
          const down = heading.getAttribute("aria-sort") === "ascending";
          all("th", table).forEach((other) => other.removeAttribute("aria-sort"));
          heading.setAttribute("aria-sort", down ? "descending" : "ascending");
          const compare = column === 0
            ? (a, b) => a.cells[0].textContent.localeCompare(b.cells[0].textContent)
            : (a, b) => number(a, column) - number(b, column);
          body.append(...[...body.rows].sort((a, b) => (down ? -1 : 1) * compare(a, b)));
        };

        tabs.forEach((button) => button.addEventListener("click", () => goTo(button.dataset.tab)));
        all("th").forEach((heading) => heading.addEventListener("click", () => sort(heading)));
        all("pre ol").forEach((list) => list.addEventListener("click", (event) => {
          const item = event.target.closest("li");
          if (item && !String(getSelection())) location.hash = `${list.closest("article").id}-L${[...list.children].indexOf(item) + 1}`;
        }));
        filter.addEventListener("input", () => {
          const wanted = filter.value.toLowerCase();
          all(".t-file").forEach((row) => { row.hidden = !row.cells[0].textContent.toLowerCase().includes(wanted); });
        });
        $("cboxClose").addEventListener("click", () => goTo(tab));
        document.addEventListener("keydown", (event) => { if (event.key === "Escape" && !viewer.hidden) goTo(tab); });
        window.addEventListener("hashchange", route);
        panels.forEach((panel) => { const lowest = panel.querySelectorAll("th")[1]; sort(lowest); });
        all("time").forEach((time) => { time.textContent = new Date(time.dateTime).toLocaleString(); });
        route();
      JS
    end
  end
end
