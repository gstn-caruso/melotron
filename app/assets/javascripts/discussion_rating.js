let discussionRatingDrag;

function discussionRatingOption(group, x) {
  return Array.from(group.querySelectorAll("input[type=radio]")).reduce((best, option) => {
    const bounds = option.getBoundingClientRect();
    const distance = Math.abs(x - (bounds.left + bounds.width / 2));
    return !best || distance < best.distance ? { option, distance } : best;
  }, null)?.option;
}

function updateDiscussionRating(group, value) {
  const fieldset = group.closest("fieldset");
  const clear = fieldset.querySelector("[data-discussion-rating-clear]");
  const status = fieldset.querySelector("[data-discussion-rating-status]");
  group.dataset.draftRating = value;
  group.toggleAttribute("data-rating-cleared", !value);
  group.querySelectorAll("input[type=radio]").forEach(option => { option.checked = option.value === value; });
  clear.value = !value && group.dataset.savedRating ? "remove" : "";
  status.textContent = !value ? status.dataset.clearMessage : "";
}

function toggleDiscussionRating(option) {
  const group = option.closest("[data-discussion-stars]");
  const selected = group.dataset.draftRating ?? group.dataset.savedRating;
  updateDiscussionRating(group, selected === option.value ? "" : option.value);
}

document.addEventListener("change", event => {
  const option = event.target.closest?.("[data-discussion-rating-option]");
  if (option) updateDiscussionRating(option.closest("[data-discussion-stars]"), option.value);
});

document.addEventListener("pointerdown", event => {
  const group = event.target.closest?.("[data-discussion-stars]");
  if (!group || !event.isPrimary || event.button !== 0) return;
  const option = discussionRatingOption(group, event.clientX);
  if (!option) return;
  discussionRatingDrag = { group, pointerId: event.pointerId, start: option, moved: false,
    previous: group.dataset.draftRating };
  group.setPointerCapture(event.pointerId);
  option.focus({ preventScroll: true });
  event.preventDefault();
});

document.addEventListener("pointermove", event => {
  const drag = discussionRatingDrag;
  if (drag?.pointerId !== event.pointerId) return;
  const option = discussionRatingOption(drag.group, event.clientX);
  if (!option || (option === drag.start && !drag.moved)) return;
  drag.moved = true;
  updateDiscussionRating(drag.group, option.value);
  option.focus({ preventScroll: true });
});

function finishDiscussionRatingDrag(event) {
  const drag = discussionRatingDrag;
  if (!drag || drag.pointerId !== event.pointerId) return;
  discussionRatingDrag = null;
  if (event.type === "pointerup") {
    const option = discussionRatingOption(drag.group, event.clientX);
    if (!option) return;
    if (drag.moved || option !== drag.start) updateDiscussionRating(drag.group, option.value);
    else toggleDiscussionRating(option);
    option.focus({ preventScroll: true });
  } else if (drag.moved) {
    if (drag.previous !== undefined) {
      updateDiscussionRating(drag.group, drag.previous);
    } else {
      // A vertical touch scroll cancels the drag without altering a saved rating.
      updateDiscussionRating(drag.group, "");
      delete drag.group.dataset.draftRating;
      drag.group.removeAttribute("data-rating-cleared");
      const fieldset = drag.group.closest("fieldset");
      fieldset.querySelector("[data-discussion-rating-clear]").value = "";
      fieldset.querySelector("[data-discussion-rating-status]").textContent = "";
    }
  }
}

document.addEventListener("pointerup", finishDiscussionRatingDrag);
document.addEventListener("pointercancel", finishDiscussionRatingDrag);
document.addEventListener("lostpointercapture", finishDiscussionRatingDrag);
document.addEventListener("click", event => {
  const option = event.target.closest?.("[data-discussion-rating-option]");
  if (!option) return;
  event.preventDefault();
  // An assistive-technology click has no preceding pointer gesture. Apply
  // after the canceled native radio activation has restored its old state.
  if (event.detail === 0) queueMicrotask(() => toggleDiscussionRating(option));
});
document.addEventListener("turbo:before-render", () => { discussionRatingDrag = null; });
