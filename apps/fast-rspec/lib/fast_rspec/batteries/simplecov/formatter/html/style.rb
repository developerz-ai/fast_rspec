# frozen_string_literal: true

module SimpleCov
  module Formatter
    class HTMLFormatter
      STYLE = <<~CSS
        :root {
          color-scheme: light dark;
          --text: #1d2329; --dim: #5d6873; --page: #fff; --panel: #f4f6f8; --rule: #d8dee4; --link: #0b5cad;
          --good: #17692f; --fair: #7d5300; --poor: #b3202c;
          --hit: #e3f5e7; --miss: #fde5e6; --part: #fff1cc; --skip: #ecebfa;
          --word: #8a2a6d; --string: #17692f; --comment: #5d6873;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --text: #e2e7ec; --dim: #98a4b0; --page: #14181c; --panel: #1d2329; --rule: #343c45; --link: #7ab7f5;
            --good: #6fce87; --fair: #e2b04a; --poor: #ff8c92;
            --hit: #16301d; --miss: #421d21; --part: #3d3111; --skip: #272540;
            --word: #e79bcb; --string: #8fd6a2; --comment: #98a4b0;
          }
        }
        * { box-sizing: border-box; }
        [hidden] { display: none !important; }
        body { margin: 0; color: var(--text); background: var(--page); font: 15px/1.5 system-ui, sans-serif; }
        #top { display: flex; flex-wrap: wrap; gap: .75rem 1.5rem; align-items: center;
          padding: .75rem 1.5rem; background: var(--panel); border-bottom: 1px solid var(--rule); }
        #top input { margin-left: auto; padding: .35rem .6rem; font: inherit; }
        time, small, footer, .file_list_container > p:first-of-type { color: var(--dim); }
        main, footer, #cboxContent { padding: 1rem 1.5rem; }
        button { font: inherit; color: inherit; cursor: pointer; background: none;
          border: 1px solid var(--rule); border-radius: 4px; padding: .25rem .7rem; }
        button:focus-visible, a:focus-visible, input:focus-visible { outline: 2px solid var(--link); outline-offset: 1px; }
        .group_tabs { display: flex; flex-wrap: wrap; gap: .4rem; }
        .group_tabs [aria-selected=true] { background: var(--link); border-color: var(--link); color: var(--page); }
        .group_tabs [aria-selected=true] small { color: inherit; }
        a { color: var(--link); }
        h2, h3 { margin: 0 0 .4rem; overflow-wrap: anywhere; }
        p { margin: .15rem 0; }
        .green { color: var(--good); } .yellow { color: var(--fair); } .red { color: var(--poor); }
        .file_list_container { overflow-x: auto; }
        table { width: 100%; margin-top: 1rem; border-collapse: collapse; font-variant-numeric: tabular-nums; }
        th button { width: 100%; padding: .3rem .5rem; border: 0; text-align: right; font-weight: 600; }
        th:first-child button { text-align: left; }
        th[aria-sort=ascending] button::after { content: " \\2191"; }
        th[aria-sort=descending] button::after { content: " \\2193"; }
        th, td { padding: 0; border-bottom: 1px solid var(--rule); }
        td { padding: .3rem .5rem; text-align: right; white-space: nowrap; }
        td:first-child { min-width: 18rem; text-align: left; white-space: normal; overflow-wrap: anywhere; }
        tbody tr:hover { background: var(--panel); }
        #cboxClose { float: right; position: sticky; top: .75rem; background: var(--panel); }
        pre { margin: 1rem 0; overflow-x: auto; border: 1px solid var(--rule); border-radius: 4px;
          font: 13px/1.55 ui-monospace, Menlo, Consolas, monospace; tab-size: 2; }
        pre ol { min-width: max-content; margin: 0; padding: 0 0 0 4.5em; background: var(--panel); }
        pre li { padding-left: .75em; background: var(--page); border-left: 4px solid transparent; }
        pre li::marker { color: var(--dim); }
        pre li:target, pre li.at { outline: 2px solid var(--link); outline-offset: -2px; }
        pre code { font: inherit; }
        li.covered { background: var(--hit); border-left-color: var(--good); }
        li.missed { background: var(--miss); border-left-color: var(--poor); }
        li.missed-branch { background: var(--part); border-left-color: var(--fair); }
        li.skipped { background: var(--skip); }
        .hits { float: right; margin: 0 .5em; color: var(--dim); }
        .word { color: var(--word); } .string { color: var(--string); } .comment { color: var(--comment); font-style: italic; }
        @media print { #top input, #cboxClose { display: none; } }
      CSS
    end
  end
end
