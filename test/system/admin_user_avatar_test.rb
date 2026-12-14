# frozen_string_literal: true

require "application_system_test_case"
require "zlib"

# Avatars are stored as uploaded — there is no server-side image processing any
# more — so the browser downscales the file before the form is submitted. This
# covers the one upload form that used to skip that step (an admin setting
# someone else's avatar).
class AdminUserAvatarTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @user = users(:verified_user)
    @upload = Rails.root.join("tmp/large-avatar.png")
    File.binwrite(@upload, png(1600, 800))
  end

  teardown { FileUtils.rm_f(@upload) }

  test "an avatar an admin sets is downscaled in the browser before it is stored" do
    sign_in_as(@admin)
    visit edit_admin_user_path(@user)

    attach_file "user_avatar", @upload, make_visible: true
    assert_selector "[data-avatar-preview-target=preview] img[alt='Avatar preview']", wait: 10

    click_on "Save changes"
    assert_no_current_path edit_admin_user_path(@user), wait: 10

    blob = @user.reload.avatar.blob
    assert_equal "image/jpeg", blob.content_type, "the browser re-encoded the chosen file"
    width, height = jpeg_dimensions(blob.download)
    assert_operator [ width, height ].max, :<=, 512,
                    "the stored image should have been downscaled (got #{width}x#{height})"
  end

  private

  # A solid-colour PNG written with the standard library: there is no image gem
  # to build a fixture with (see the Gemfile).
  def png(width, height, rgb = [ 30, 120, 200 ])
    pixels = ("\x00".b + (rgb.pack("C3") * width)) * height
    ihdr = [ width, height, 8, 2, 0, 0, 0 ].pack("NNCCCCC")
    chunk = ->(type, data) { [ data.bytesize ].pack("N") + type + data + [ Zlib.crc32(type + data) ].pack("N") }

    "\x89PNG\r\n\x1a\n".b + chunk.call("IHDR", ihdr) +
      chunk.call("IDAT", Zlib::Deflate.deflate(pixels)) + chunk.call("IEND", "")
  end

  # Width/height from a baseline JPEG's SOF marker (the browser re-encodes to JPEG).
  def jpeg_dimensions(bytes)
    i = 2
    while i < bytes.bytesize - 8
      return nil unless bytes.getbyte(i) == 0xFF

      marker = bytes.getbyte(i + 1)
      length = bytes.byteslice(i + 2, 2).unpack1("n")
      if marker.between?(0xC0, 0xCF) && ![ 0xC4, 0xC8, 0xCC ].include?(marker)
        height, width = bytes.byteslice(i + 5, 4).unpack("nn")
        return [ width, height ]
      end
      i += 2 + length
    end
    nil
  end
end
