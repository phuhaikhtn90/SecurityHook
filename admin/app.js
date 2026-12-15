"use strict";

const channels = { slack: "Slack", codex: "Codex" };
const categories = { secret: "Credentials", personal: "Personal data", financial: "Financial data" };
const byID = (id) => document.getElementById(id);
const channelPanel = byID("channels");
const table = byID("rules");
const save = byID("save");
let state;
let saved;
let saving = false;

function status(text, error = false) {
  byID("status").textContent = text;
  byID("status").classList.toggle("error", error);
}

function make(tag, name, text) {
  const element = document.createElement(tag);
  if (name) element.className = name;
  if (text) element.textContent = text;
  return element;
}

function toggle(checked, label, update) {
  const box = make("label", "toggle");
  const input = make("input");
  input.type = "checkbox";
  input.checked = checked;
  input.setAttribute("aria-label", label);
  const caption = make("span", "state", checked ? "On" : "Off");
  input.addEventListener("change", () => {
    caption.textContent = input.checked ? "On" : "Off";
    update(input.checked);
  });
  box.append(input, caption);
  return box;
}

function dirty() {
  return Boolean(state && JSON.stringify(state.policy) !== saved);
}

function changed() {
  save.disabled = saving || !dirty();
  updateChannelCounts();
}

function overrides(id) {
  return state.policy.rules[id] ?? {};
}

function changeRule(rule, key, value) {
  const override = { ...overrides(rule.id) };
  const defaultValue = key === "label" ? rule.label : true;
  if (value === defaultValue) delete override[key];
  else override[key] = value;
  if (Object.keys(override).length) state.policy.rules[rule.id] = override;
  else delete state.policy.rules[rule.id];
  changed();
}

function updateChannelCounts() {
  Object.keys(channels).forEach((id) => {
    const count = state.rules.filter((rule) => overrides(rule.id)[id] !== false).length;
    byID(id + "-count").textContent = state.policy.channels[id]
      ? count + (count === 1 ? " active rule" : " active rules") : "All rules paused";
  });
}

function renderChannels() {
  channelPanel.replaceChildren();
  for (const [id, name] of Object.entries(channels)) {
    const card = make("div", "channel");
    const description = make("div");
    const count = make("small");
    count.id = id + "-count";
    description.append(make("strong", "", name), count);
    card.append(description, toggle(state.policy.channels[id], "Protect " + name, (enabled) => {
      state.policy.channels[id] = enabled;
      changed();
    }));
    channelPanel.append(card);
  }
  updateChannelCounts();
}

function renderRules() {
  if (!state) return;
  const query = byID("search").value.toLocaleLowerCase("en");
  const category = byID("category").value;
  const rules = state.rules.filter((rule) => (!category || rule.category === category)
    && [rule.id, rule.label, overrides(rule.id).label || ""].join(" ").toLocaleLowerCase("en").includes(query));
  byID("count").textContent = rules.length + " / " + state.rules.length + " rules";
  byID("empty").hidden = Boolean(rules.length);
  table.replaceChildren();
  for (const rule of rules) {
    const row = make("tr");
    const ruleCell = make("td");
    const title = make("input", "rule-name");
    title.value = overrides(rule.id).label ?? rule.label;
    title.maxLength = 120;
    title.setAttribute("aria-label", "Display name for " + rule.label);
    title.addEventListener("input", () => changeRule(rule, "label", title.value.trim() || rule.label));
    title.addEventListener("blur", () => { title.value = overrides(rule.id).label ?? rule.label; });
    const detail = make("details", "rule-detail");
    detail.append(make("summary", "", "View detection pattern"), make("code", "pattern", rule.expression));
    ruleCell.append(title, make("p", "rule-meta", categories[rule.category]), detail);
    row.append(ruleCell);
    for (const [id, name] of Object.entries(channels)) {
      const cell = make("td");
      cell.append(toggle(overrides(rule.id)[id] !== false, rule.label + " · " + name,
        (enabled) => changeRule(rule, id, enabled)));
      row.append(cell);
    }
    table.append(row);
  }
}

async function request(method = "GET", payload) {
  const response = await fetch("/api/settings", {
    method, ...(payload ? { headers: { "Content-Type": "application/json" }, body: JSON.stringify(payload) } : {}),
  });
  const result = await response.json();
  if (!response.ok) throw new Error(result.error || "Could not connect to the settings page.");
  return result;
}

save.addEventListener("click", async () => {
  saving = true;
  changed();
  const policy = structuredClone(state.policy);
  try {
    const result = await request("PUT", { policy, revision: state.revision });
    state.revision = result.revision;
    saved = JSON.stringify(policy);
    status(result.webSynced ? "Saved. If you use Slack Web, reload the Chrome extension and the Slack tab."
      : "Saved for the macOS app and Codex. The Slack Web extension could not be updated.", !result.webSynced);
  } catch (error) {
    status(error.message, true);
  } finally {
    saving = false;
    changed();
  }
});

byID("search").addEventListener("input", renderRules);
byID("category").addEventListener("change", renderRules);
window.addEventListener("beforeunload", (event) => {
  if (dirty()) event.preventDefault();
});
request().then((result) => {
  state = result;
  saved = JSON.stringify(state.policy);
  renderChannels();
  renderRules();
}).catch((error) => status(error.message, true));
