import { Controller } from "@hotwired/stimulus";

// Connects to data-controller="zakat-share"
//
// The share as a percentage or as an amount in the assessment currency. Whichever the user types,
// the server works out the other (from the value on the report date and that
// date's rate) and this controller fills it in. The hidden basis field tells
// the server which one the user typed when the form is saved.
export default class extends Controller {
  static targets = ["percent", "amount", "basis", "frame"];
  static values = { url: String };

  disconnect() {
    clearTimeout(this.timer);
  }

  fromPercent() {
    this.#ask("percent", { share_percent: this.percentTarget.value });
  }

  fromAmount() {
    this.#ask("amount", { share_amount: this.amountTarget.value });
  }

  // Fills the field the user did not type, from the server's answer.
  filled() {
    const result = this.frameTarget.querySelector(
      "[data-zakat-share-target], [data-testid='zakat-share-preview']",
    );
    if (!result) return;

    if (this.basisTarget.value === "percent") {
      this.amountTarget.value = result.dataset.amount || "";
    } else {
      this.percentTarget.value = result.dataset.percent || "";
    }
  }

  #ask(basis, values) {
    this.basisTarget.value = basis;
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      const params = new URLSearchParams({ share_basis: basis, ...values });
      this.frameTarget.src = `${this.urlValue}?${params}`;
    }, 250);
  }
}
