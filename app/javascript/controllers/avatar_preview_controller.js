import { Controller } from "@hotwired/stimulus"

// Single-image avatar picker with client-side downscaling + instant preview.
// Mirrors the record-photo upload logic, but for one has_one_attached :avatar.
// On pick: resize to a square-ish max dimension, re-encode as JPEG, swap the
// resized file back into the input (so that's what submits), and preview it in
// place of the current avatar. Upload happens on form submit (multipart).
export default class extends Controller {
  static targets = ["input", "preview"]
  static values = {
    maxDimension: { type: Number, default: 512 },
    quality: { type: Number, default: 0.85 }
  }

  async change() {
    const file = this.inputTarget.files && this.inputTarget.files[0]
    if (!file) return

    try {
      const resized = await this.resize(file)
      if (resized) {
        const dt = new DataTransfer()
        dt.items.add(resized)
        this.inputTarget.files = dt.files
        this.showPreview(resized)
        return
      }
    } catch (e) {
      console.warn("Avatar resize skipped:", e)
    }
    this.showPreview(file)
  }

  showPreview(file) {
    if (!this.hasPreviewTarget) return
    this.revoke()
    this.objectUrl = URL.createObjectURL(file)

    // Replace whatever is in the preview slot (initial letter or old image)
    // with the chosen image, keeping the existing sizing classes.
    const existing = this.previewTarget.querySelector("img, div")
    const classes = existing ? existing.getAttribute("class") : "w-20 h-20 rounded-lg object-cover"
    const img = document.createElement("img")
    img.src = this.objectUrl
    img.className = classes.replace(/bg-primary|bg-accent|flex|items-center|justify-center|font-bold|text-on-dark|shadow-lg|shadow-primary\/10/g, "").trim() + " object-cover"
    img.alt = "Avatar preview"
    this.previewTarget.replaceChildren(img)
  }

  async resize(file) {
    if (!file.type.startsWith("image/")) return null
    const bitmap = await this.decode(file)
    if (!bitmap) return null

    const { width, height } = bitmap
    const longEdge = Math.max(width, height)
    const scale = longEdge > this.maxDimensionValue ? this.maxDimensionValue / longEdge : 1
    const targetW = Math.round(width * scale)
    const targetH = Math.round(height * scale)

    const canvas = document.createElement("canvas")
    canvas.width = targetW
    canvas.height = targetH
    canvas.getContext("2d").drawImage(bitmap, 0, 0, targetW, targetH)
    if (bitmap.close) bitmap.close()

    const blob = await new Promise((resolve) =>
      canvas.toBlob(resolve, "image/jpeg", this.qualityValue)
    )
    if (!blob) return null

    const name = (file.name || "avatar").replace(/\.[^.]+$/, "") + ".jpg"
    return new File([ blob ], name, { type: "image/jpeg", lastModified: Date.now() })
  }

  async decode(file) {
    if (window.createImageBitmap) {
      try {
        return await createImageBitmap(file, { imageOrientation: "from-image" })
      } catch (e) {
        // fall through
      }
    }
    return await this.decodeViaImage(file)
  }

  decodeViaImage(file) {
    return new Promise((resolve, reject) => {
      const url = URL.createObjectURL(file)
      const img = new Image()
      img.onload = () => { URL.revokeObjectURL(url); resolve(img) }
      img.onerror = () => { URL.revokeObjectURL(url); reject(new Error("decode failed")) }
      img.src = url
    })
  }

  revoke() {
    if (this.objectUrl) {
      URL.revokeObjectURL(this.objectUrl)
      this.objectUrl = null
    }
  }

  disconnect() {
    this.revoke()
  }
}
