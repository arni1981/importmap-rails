require "test_helper"
require "json"

class CommandsTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::Isolation

  setup do
    @tmpdir = Dir.mktmpdir
    FileUtils.cp_r("#{__dir__}/dummy", @tmpdir)
    Dir.chdir("#{@tmpdir}/dummy")
  end

  teardown do
    FileUtils.remove_entry(@tmpdir) if @tmpdir
  end

  test "json command prints JSON with imports" do
    out, _err = run_importmap_command("json")

    assert_includes JSON.parse(out), "imports"
  end

  test "pin command without arguments does not raise" do
    out, _err = run_importmap_command("pin")

    assert_includes out, "Couldn't find any packages"
  end

  test "unpin command without arguments does not raise" do
    out, _err = run_importmap_command("unpin")

    assert_includes out, "Couldn't find any packages"
  end

  test "update command prints message of no outdated packages" do
    out, _err = run_importmap_command("update")

    assert_includes out, "No outdated"
  end

  test "update command prints confirmation of pin with outdated packages" do
    FileUtils.cp("#{__dir__}/fixtures/files/outdated_import_map.rb", "#{@tmpdir}/dummy/config/importmap.rb")

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"
  end

  test "pristine command redownloads all pinned packages" do
    FileUtils.cp("#{__dir__}/fixtures/files/outdated_import_map.rb", "#{@tmpdir}/dummy/config/importmap.rb")

    out, _err = run_importmap_command("pin", "md5@2.2.0")

    assert_includes out, 'Pinning "md5" to vendor/javascript/md5.js via download from https://ga.jspm.io/npm:md5@2.2.0/md5.js'

    original = File.read("#{@tmpdir}/dummy/vendor/javascript/md5.js")
    File.write("#{@tmpdir}/dummy/vendor/javascript/md5.js", "corrupted")

    out, _err = run_importmap_command("pristine")

    assert_includes out, 'Downloading "md5" to vendor/javascript/md5.js from https://ga.jspm.io/npm:md5@2.2.0'
    assert_equal original, File.read("#{@tmpdir}/dummy/vendor/javascript/md5.js")
  end

  test "pristine command redownloads subpath pins in their own version" do
    importmap_config(<<~PINS.chomp)
      pin "buffer", to: "https://ga.jspm.io/npm:@jspm/core@2.0.0/nodelibs/browser/buffer.js"
      pin "photoswipe/lightbox", to: "photoswipe--lightbox.js" # @5.4.3
    PINS

    out, _err = run_importmap_command("pristine")

    assert_includes out, 'Skipping "@jspm/core"'
    vendored = File.read("#{@tmpdir}/dummy/vendor/javascript/photoswipe--lightbox.js")
    assert vendored.start_with?("// photoswipe/lightbox@5.4.3 downloaded from")
    assert_not File.exist?("#{@tmpdir}/dummy/vendor/javascript/photoswipe.js")
  end

  test "pristine command redownloads pins of a package that are on different versions" do
    importmap_config(<<~PINS.chomp)
      pin "photoswipe" # @5.4.2
      pin "photoswipe/lightbox", to: "photoswipe--lightbox.js" # @5.4.3
    PINS

    run_importmap_command("pristine")

    vendor_path = "#{@tmpdir}/dummy/vendor/javascript"
    assert File.read("#{vendor_path}/photoswipe.js").start_with?("// photoswipe@5.4.2 downloaded from")
    assert File.read("#{vendor_path}/photoswipe--lightbox.js").start_with?("// photoswipe/lightbox@5.4.3 downloaded from")
  end

  test "pristine command redownloads the other pins when one can't be resolved" do
    importmap_config(<<~PINS.chomp)
      pin "md5" # @2.2.0
      pin "flatpickr/dist/l10n/is.js", to: "flatpickr--dist--l10n--is.js.js" # @4.6.13
    PINS
    vendor_path = "#{@tmpdir}/dummy/vendor/javascript"
    FileUtils.mkdir_p(vendor_path)
    File.write("#{vendor_path}/flatpickr--dist--l10n--is.js.js", "from another CDN")

    status = nil
    out, err = capture_subprocess_io { status = system("bin/importmap", "pristine") }

    assert_equal false, status
    assert_empty err
    assert_includes out, %(Skipping "flatpickr@4.6.13/dist/l10n/is.js" since it can't be resolved on jspm)
    assert File.read("#{vendor_path}/md5.js").start_with?("// md5@2.2.0 downloaded from")
    assert_equal "from another CDN", File.read("#{vendor_path}/flatpickr--dist--l10n--is.js.js")
  end

  test "update command preserves preload false option" do
    importmap_config('pin "md5", to: "https://cdn.skypack.dev/md5@2.2.0", preload: false')

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, "preload: false"
    assert_includes updated_content, "# @2.3.0"
  end

  test "update command preserves preload true option" do
    importmap_config('pin "md5", to: "https://cdn.skypack.dev/md5@2.2.0", preload: true')

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, "preload: true"
  end

  test "update command preserves custom preload string option" do
    importmap_config('pin "md5", to: "https://cdn.skypack.dev/md5@2.2.0", preload: "custom"')

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, 'preload: "custom"'
  end

  test "update command removes existing integrity" do
    importmap_config('pin "md5", to: "https://cdn.skypack.dev/md5@2.2.0", integrity: "sha384-oldintegrity"')

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_not_includes updated_content, "integrity:"
  end

  test "update command only keeps preload option" do
    importmap_config('pin "md5", to: "https://cdn.skypack.dev/md5@2.2.0", preload: false, integrity: "sha384-oldintegrity"')

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, "preload: false"
    assert_not_includes updated_content, "to:"
    assert_not_includes updated_content, "integrity:"
  end

  test "update command handles packages with different quote styles" do
    importmap_config("pin 'md5', to: 'https://cdn.skypack.dev/md5@2.2.0', preload: false")

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, "preload: false"
  end

  test "update command preserves options with version comments" do
    importmap_config('pin "md5", to: "https://cdn.skypack.dev/md5@2.2.0", preload: false # @2.2.0')

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, "preload: false"
    assert_includes updated_content, "# @2.3.0"
    assert_not_includes updated_content, "# @2.2.0"
  end

  test "update command handles whitespace variations in pin options" do
    importmap_config('pin "md5",   to:  "https://cdn.skypack.dev/md5@2.2.0",  preload:  false   ')

    out, _err = run_importmap_command("update")

    assert_includes out, "Pinning"

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_equal 4, updated_content.lines.size
    assert_includes updated_content, "preload: false"
  end

  test "update command updates subpath pins and preserves their options" do
    importmap_config('pin "photoswipe/lightbox", to: "photoswipe--lightbox.js", preload: false # @5.4.3')

    run_importmap_command("update")

    pins = File.readlines("#{@tmpdir}/dummy/config/importmap.rb", chomp: true)
    assert_equal 1, pins.size
    assert_match(/\Apin "photoswipe\/lightbox", to: "photoswipe--lightbox.js", preload: false # @/, pins.first)
    assert_not_includes pins.first, "@5.4.3"
  end

  test "update command keeps all pins of a package on the same version" do
    importmap_config(<<~PINS.chomp)
      pin "photoswipe" # @5.4.2
      pin "photoswipe/lightbox", to: "photoswipe--lightbox.js" # @5.4.3
    PINS

    run_importmap_command("update")

    versions = File.read("#{@tmpdir}/dummy/config/importmap.rb").scan(/# @(\S+)/).flatten
    assert_equal 2, versions.size
    assert_equal 1, versions.uniq.size
    assert_not_includes ["5.4.2", "5.4.3"], versions.first
  end

  test "update command names a subpath that can't be resolved and changes nothing" do
    importmap_config(<<~PINS.chomp)
      pin "md5" # @2.2.0
      pin "photoswipe/nope", to: "photoswipe--nope.js" # @5.4.3
    PINS
    original = File.read("#{@tmpdir}/dummy/config/importmap.rb")

    status = nil
    out, err = capture_subprocess_io { status = system("bin/importmap", "update") }

    assert_equal false, status
    assert_includes out, "No './nope' exports subpath"
    assert_empty err
    assert_equal original, File.read("#{@tmpdir}/dummy/config/importmap.rb")
  end

  test "update command skips packages pinned under another name" do
    buffer_pin = 'pin "buffer", to: "https://ga.jspm.io/npm:@jspm/core@2.0.0/nodelibs/browser/buffer.js"'
    importmap_config("#{buffer_pin}\npin \"md5\" # @2.2.0")

    out, _err = run_importmap_command("update")

    assert_includes out, 'Skipping "@jspm/core"'
    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, buffer_pin
    assert_includes updated_content, 'pin "md5" # @2.3.0'
    assert_not_includes updated_content, 'pin "@jspm/core"'
  end

  test "update command does nothing when every outdated package is pinned under another name" do
    importmap_config('pin "buffer", to: "https://ga.jspm.io/npm:@jspm/core@2.0.0/nodelibs/browser/buffer.js"')

    out, _err = run_importmap_command("update")

    assert_equal %(Skipping "@jspm/core" since it's pinned under another name\n), out
  end

  test "update command preserves preload option of dependencies" do
    importmap_config(<<~PINS.chomp)
      pin "md5" # @2.2.0
      pin "crypt", preload: false
    PINS

    run_importmap_command("update")

    assert_includes File.read("#{@tmpdir}/dummy/config/importmap.rb"), 'pin "crypt", preload: false # @0.0.2'
  end

  test "pin command preserves preload options unless given" do
    importmap_config(<<~PINS.chomp)
      pin "md5", preload: ['application', 'admin'] # @2.2.0
      pin "crypt", preload: false # @0.0.2
    PINS

    run_importmap_command("pin", "md5@2.3.0")

    updated_content = File.read("#{@tmpdir}/dummy/config/importmap.rb")
    assert_includes updated_content, 'pin "md5", preload: ["application", "admin"] # @2.3.0'
    assert_includes updated_content, 'pin "crypt", preload: false # @0.0.2'

    run_importmap_command("pin", "md5@2.3.0", "--preload", "true")

    assert_includes File.read("#{@tmpdir}/dummy/config/importmap.rb"), 'pin "md5", preload: true # @2.3.0'
  end

  private
    def importmap_config(content)
      File.write("#{@tmpdir}/dummy/config/importmap.rb", "#{content}\n")
    end

    def run_importmap_command(command, *args)
      capture_subprocess_io { system("bin/importmap", command, *args, exception: true) }
    end
end
