import "./styles.css";
import { createHudBridge } from "./bridge.ts";
import { HudAppController } from "./ui.ts";

const root = document.querySelector<HTMLElement>("#app");

if (root) {
  const bridge = createHudBridge();
  const controller = new HudAppController(root, bridge);
  void controller.mount();
}
