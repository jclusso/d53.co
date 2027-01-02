import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["announcement"]

  disconnect() {
    clearTimeout(this.timeout);
  }

  // The text lives in the button's value because Stimulus params turn a TXT
  // record like "12345" or "{}" into a number or an object.
  async copy({ currentTarget: button }) {
    await navigator.clipboard.writeText(button.value);

    this.#reset();
    this.copied = button;
    button.toggleAttribute("data-copied", true);
    this.announcementTarget.hidden = false;
    this.timeout = setTimeout(() => this.#reset(), 2000);
  }

  #reset() {
    clearTimeout(this.timeout);
    this.copied?.removeAttribute("data-copied");
    this.announcementTarget.hidden = true;
  }
}
