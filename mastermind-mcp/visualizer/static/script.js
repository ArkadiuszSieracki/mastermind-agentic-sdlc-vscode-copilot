(function () {
  const buttons = Array.from(document.querySelectorAll(".event-button"));
  const details = Array.from(document.querySelectorAll(".event-details"));

  function activate(targetId) {
    buttons.forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.target === targetId);
    });
    details.forEach((panel) => {
      panel.classList.toggle("active", panel.id === targetId);
    });
  }

  buttons.forEach((btn) => {
    btn.addEventListener("click", () => activate(btn.dataset.target));
  });

  if (buttons.length > 0) {
    activate(buttons[0].dataset.target);
  }
})();
