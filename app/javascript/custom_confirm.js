import { Turbo } from "@hotwired/turbo-rails"

Turbo.config.forms.confirm = (message, elementOrType = "confirm") => {
  return new Promise((resolve) => {
    // Create the modal container
    const dialog = document.createElement("div")
    dialog.className = "fixed inset-0 z-[9999] flex items-center justify-center bg-black/80 backdrop-blur-sm p-4 transition-opacity duration-200 opacity-0"

    // If elementOrType is a DOM element (passed by Turbo), default to "confirm"
    // If it's the string "alert", use alert mode.
    const type = (elementOrType === "alert") ? "alert" : "confirm"

    const isAlert = type === "alert"
    const title = isAlert ? "Heads up!" : "Are you sure?"
    const iconColor = isAlert ? "text-warning-ink" : "text-danger-ink"
    const iconBg = isAlert ? "bg-warning/15" : "bg-danger/15"
    const acceptColor = isAlert ? "bg-warning hover:bg-warning-ink border-warning-ink shadow-primary/10" : "bg-danger hover:bg-danger-ink border-danger-ink shadow-primary/10"
    const acceptText = isAlert ? "Close" : "Continue"

    dialog.innerHTML = `
      <div class="bg-surface border border-border rounded-2xl shadow-2xl max-w-sm w-full p-6 text-center transform transition-all duration-200 scale-95 opacity-0">
        <div class="mb-4">
          <div class="mx-auto flex items-center justify-center h-14 w-14 rounded-full ${iconBg} ${iconColor} mb-4 border border-border">
            <svg class="h-7 w-7" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
            </svg>
          </div>
          <h3 class="text-2xl font-bold text-primary mb-2 tracking-tight">${title}</h3>
          <p id="custom-modal-message" class="text-muted text-base whitespace-pre-wrap"></p>
        </div>
        <div class="flex gap-3 justify-center mt-8">
          ${!isAlert ? `<button type="button" id="confirm-cancel-btn" class="px-5 py-2.5 bg-surface text-foreground rounded-xl hover:bg-surface-2 font-bold transition-colors border border-border-strong w-full">Cancel</button>` : ""}
          <button type="button" id="confirm-accept-btn" class="px-5 py-2.5 ${acceptColor} ${isAlert ? 'text-primary' : 'text-on-dark'} rounded-xl font-bold transition-colors border shadow-lg w-full">${acceptText}</button>
        </div>
      </div>
    `

    // Set message via textContent to prevent XSS
    dialog.querySelector("#custom-modal-message").textContent = message

    document.body.appendChild(dialog)

    // Trigger enter animation
    requestAnimationFrame(() => {
      dialog.classList.remove('opacity-0')
      dialog.firstElementChild.classList.remove('scale-95', 'opacity-0')
      dialog.firstElementChild.classList.add('scale-100', 'opacity-100')
    })

    const cancelBtn = dialog.querySelector("#confirm-cancel-btn")
    const acceptBtn = dialog.querySelector("#confirm-accept-btn")

    // Handle closing and escaping
    const closeDialog = (result) => {
      dialog.classList.add('opacity-0')
      dialog.firstElementChild.classList.remove('scale-100', 'opacity-100')
      dialog.firstElementChild.classList.add('scale-95', 'opacity-0')

      document.removeEventListener('keydown', handleKeydown)

      setTimeout(() => {
        dialog.remove()
        resolve(result)
      }, 200)
    }

    const handleKeydown = (e) => {
      if (e.key === 'Escape') {
        closeDialog(false)
      } else if (e.key === 'Enter') {
        closeDialog(true)
      }
    }

    document.addEventListener('keydown', handleKeydown)
    if (cancelBtn) cancelBtn.addEventListener("click", () => closeDialog(false))
    acceptBtn.addEventListener("click", () => closeDialog(true))
  })
}

// Global alert replacement
window.customAlert = (message) => Turbo.config.forms.confirm(message, "alert")
