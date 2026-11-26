import { readFileSync } from "node:fs";

const js = readFileSync("priv/ui/onboarding_card.js", "utf8");
const index = readFileSync("priv/ui/index.html", "utf8");
const app = readFileSync("priv/ui/app.html", "utf8");

const required = ["Монте-Карло", "1885–1913", "человек", "документооборота"];
const forbidden = ["Cursus Publicus", "32 фронтира Gleam", "v54.3.0"];

for (const text of required) {
  if (!js.includes(text)) throw new Error(`onboarding: нет обязательного текста "${text}"`);
}
for (const text of forbidden) {
  if (js.includes(text)) throw new Error(`onboarding: остался жаргон "${text}"`);
}
for (const text of forbidden) {
  if (index.includes(text)) throw new Error(`index.html: остался жаргон "${text}"`);
}
if (!index.includes("/app/static/onboarding_card.js")) throw new Error("index.html: не подключён onboarding_card.js");
if (!app.includes("/app/static/onboarding_card.js")) throw new Error("app.html: не подключён onboarding_card.js");
if (!app.includes("FrontierDoc — открытая система документооборота и моделирования процессов")) {
  throw new Error("app.html: не обновлён title");
}
console.log("ONBOARDING_CARD_TEST_OK 5/5");
