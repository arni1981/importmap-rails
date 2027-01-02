require "test_helper"
require "importmap/packager"
require "minitest/mock"

class Importmap::PackagerTest < ActiveSupport::TestCase
  setup { @packager = Importmap::Packager.new(Rails.root.join("config/importmap.rb")) }

  test "successful import with mock" do
    response = Class.new do
      def body
        { "map" => { "imports" => imports } }.to_json
      end

      def imports
        {
          "react" => "https://ga.jspm.io/npm:react@17.0.2/index.js",
          "object-assign" => "https://ga.jspm.io/npm:object-assign@4.1.1/index.js"
        }
      end

      def code() "200" end
    end.new

    @packager.stub(:post_json, response) do
      result = @packager.import("react@17.0.2")
      assert_equal response.imports, result[:imports]
    end
  end

  test "missing import with mock" do
    response = Class.new { def code() "404" end }.new

    @packager.stub(:post_json, response) do
      assert_nil @packager.import("missing-package-that-doesnt-exist@17.0.2")
    end
  end

  test "missing import with unauthorized response" do
    response = Struct.new(:code, :body).new("401", { "error" => "Error: Not Found" }.to_json)

    @packager.stub(:post_json, response) do
      assert_nil @packager.import("missing-package-that-doesnt-exist@17.0.2")
    end
  end

  test "import of an unknown subpath raises the service error" do
    message = "Error: No './nope' exports subpath defined in https://ga.jspm.io/npm:photoswipe@5.4.4/"
    response = Struct.new(:code, :body).new("401", { "error" => message }.to_json)

    @packager.stub(:post_json, response) do
      error = assert_raises(Importmap::Packager::ServiceError) { @packager.import("photoswipe/nope") }
      assert_equal message, error.message
    end
  end

  test "failed request with mock" do
    Net::HTTP.stub(:post, proc { raise "Unexpected Error" }) do
      assert_raises(Importmap::Packager::HTTPError) do
        @packager.import("missing-package-that-doesnt-exist@17.0.2")
      end
    end
  end

  test "failed import with service error message" do
    response = Class.new do
      def body() { "error" => "Unable to resolve npm:missing-package@^1.0.0" }.to_json end
      def code() "500" end
    end.new

    @packager.stub(:post_json, response) do
      error = assert_raises(Importmap::Packager::ServiceError) do
        @packager.import("missing-package@1.0.0")
      end

      assert_kind_of Importmap::Packager::Error, error
      assert_equal "Unable to resolve npm:missing-package@^1.0.0", error.message
    end
  end

  test "download strips the source map comment that ends the file" do
    assert_equal "run();\n", vendored_source_of("run();\n//# sourceMappingURL=index.js.map")
    assert_no_match "sourceMappingURL", vendored_source_of("run();\n//# sourceMappingURL=index.js.map\n")
  end

  # es-module-shims 2.8.4 opens a line of a template literal with a source map comment, and stripping it truncated the file.
  test "download keeps a source map comment inside a template literal" do
    source = "const map = `\n//# sourceMappingURL=${url}`;\nrun(map);\n"

    assert_equal source, vendored_source_of(source + "//# sourceMappingURL=index.js.map")
  end

  test "packaged?" do
    assert @packager.packaged?("md5")
    assert_not @packager.packaged?("md5-extension")
  end

  test "pin_for" do
    assert_equal %(pin "react", to: "https://cdn/react"), @packager.pin_for("react", "https://cdn/react")
    assert_equal(
      %(pin "react", to: "https://cdn/react", preload: true),
      @packager.pin_for("react", "https://cdn/react", preloads: ["true"])
    )
    assert_equal(
      %(pin "react", to: "https://cdn/react", preload: false),
      @packager.pin_for("react", "https://cdn/react", preloads: ["false"])
    )
    assert_equal(
      %(pin "react", to: "https://cdn/react", preload: "foo"),
      @packager.pin_for("react", "https://cdn/react", preloads: ["foo"])
    )
    assert_equal(
      %(pin "react", to: "https://cdn/react", preload: ["foo", "bar"]),
      @packager.pin_for("react", "https://cdn/react", preloads: ["foo", "bar"])
    )

    assert_equal %(pin "react"), @packager.pin_for("react")
    assert_equal %(pin "react", preload: true), @packager.pin_for("react", preloads: ["true"])
  end

  test "vendored_pin_for" do
    assert_equal %(pin "react" # @17.0.2), @packager.vendored_pin_for("react", "https://cdn/react@17.0.2")
    assert_equal %(pin "javascript/react", to: "javascript--react.js" # @17.0.2), @packager.vendored_pin_for("javascript/react", "https://cdn/react@17.0.2")
    assert_equal %(pin "react", preload: true # @17.0.2), @packager.vendored_pin_for("react", "https://cdn/react@17.0.2", ["true"])
    assert_equal %(pin "react", preload: false # @17.0.2), @packager.vendored_pin_for("react", "https://cdn/react@17.0.2", ["false"])
    assert_equal %(pin "react", preload: "foo" # @17.0.2), @packager.vendored_pin_for("react", "https://cdn/react@17.0.2", ["foo"])
    assert_equal %(pin "react", preload: ["foo", "bar"] # @17.0.2), @packager.vendored_pin_for("react", "https://cdn/react@17.0.2", ["foo", "bar"])
    assert_equal %(pin "#dist/modules/src/node.js", to: "dist--modules--src--node.js.js" # @2.1.0), @packager.vendored_pin_for("#dist/modules/src/node.js", "https://ga.jspm.io/npm:@jspm/core@2.1.0/nodelibs/@empty.js")
  end

  test "vendored_pin_for keeps the prerelease version" do
    assert_equal %(pin "react" # @19.0.0-rc.1), @packager.vendored_pin_for("react", "https://ga.jspm.io/npm:react@19.0.0-rc.1/index.js")
  end

  test "download strips a leading hash from the vendored filename" do
    Dir.mktmpdir do |vendor_path|
      packager = Importmap::Packager.new(Rails.root.join("config/importmap.rb"), vendor_path: vendor_path)
      response = Struct.new(:code, :body).new("200", "export default {}")

      Net::HTTP.stub(:get_response, response) do
        packager.download("#dist/modules/src/node.js", "https://ga.jspm.io/npm:@jspm/core@2.1.0/nodelibs/@empty.js")
      end

      assert File.exist?(File.join(vendor_path, "dist--modules--src--node.js.js"))
      refute File.exist?(File.join(vendor_path, "#dist--modules--src--node.js.js"))
    end
  end

  test "versioned_pins_for returns every versioned pin of a package" do
    packager = Importmap::Packager.new(create_temp_importmap(<<~PINS))
      pin "chart.js" # @4.5.0
      pin "chart.js/auto", to: "chart.js--auto.js", preload: false # @4.5.0
      pin "chart.js/helpers", to: "https://ga.jspm.io/npm:chart.js@4.5.0/helpers/helpers.js"
      pin "chart.js/local", to: "local_chart.js"
      pin "chart.js-plugin" # @1.0.0
      pin "@scope/package/subpath", to: "@scope--package--subpath.js" # @1.0.0
    PINS

    assert_equal ["chart.js", "chart.js/auto", "chart.js/helpers"], packager.versioned_pins_for("chart.js")
    assert_equal ["@scope/package/subpath"], packager.versioned_pins_for("@scope/package")
  end

  test "versioned_pins_for only returns pins with the given version" do
    packager = Importmap::Packager.new(create_temp_importmap(<<~PINS))
      pin "chart.js" # @4.5.0
      pin "chart.js/auto", to: "chart.js--auto.js" # @4.5.0-beta.1
      pin "chart.js/helpers", to: "https://ga.jspm.io/npm:chart.js@4.5.0/helpers/helpers.js"
    PINS

    assert_equal ["chart.js", "chart.js/helpers"], packager.versioned_pins_for("chart.js", version: "4.5.0")
    assert_equal ["chart.js/auto"], packager.versioned_pins_for("chart.js", version: "4.5.0-beta.1")
  end

  test "versioned_pins_for is empty when the package is pinned under another name" do
    packager = Importmap::Packager.new(create_temp_importmap(
      'pin "buffer", to: "https://ga.jspm.io/npm:@jspm/core@2.0.0/nodelibs/browser/buffer.js"'))

    assert_empty packager.versioned_pins_for("@jspm/core")
  end

  test "extract_existing_pin_options with single-quoted preload array" do
    packager = Importmap::Packager.new(create_temp_importmap("pin 'package1', preload: ['foo', 'bar']"))

    assert_equal({ "package1" => { preload: ["foo", "bar"] } }, packager.extract_existing_pin_options("package1"))
  end

  test "extract_existing_pin_options with preload false" do
    temp_importmap = create_temp_importmap('pin "package1", preload: false')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({ preload: false }, options)
  end

  test "extract_existing_pin_options with preload true" do
    temp_importmap = create_temp_importmap('pin "package1", preload: true')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({ preload: true }, options)
  end

  test "extract_existing_pin_options with custom preload string" do
    temp_importmap = create_temp_importmap('pin "package1", preload: "custom"')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({ preload: "custom" }, options)
  end

  test "extract_existing_pin_options with custom preload array" do
    temp_importmap = create_temp_importmap('pin "package1", preload: ["custom1", "custom2"]')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({ preload: ["custom1", "custom2"] }, options)
  end

  test "extract_existing_pin_options with to option only" do
    temp_importmap = create_temp_importmap('pin "package1", to: "custom_path.js"')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({}, options)
  end

  test "extract_existing_pin_options with integrity option only" do
    temp_importmap = create_temp_importmap('pin "package1", integrity: "sha384-abcdef1234567890"')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({}, options)
  end

  test "extract_existing_pin_options with multiple options" do
    temp_importmap = create_temp_importmap('pin "package1", to: "path.js", preload: false, integrity: "sha384-abcdef1234567890"')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({ preload: false }, options)
  end

  test "extract_existing_pin_options with version comment" do
    temp_importmap = create_temp_importmap('pin "package1", preload: false # @2.0.0')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({ preload: false }, options)
  end

  test "extract_existing_pin_options with no options" do
    temp_importmap = create_temp_importmap('pin "package1"')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "package1")

    assert_equal({}, options)
  end

  test "extract_existing_pin_options with nonexistent package" do
    temp_importmap = create_temp_importmap('pin "package1", preload: false')
    packager = Importmap::Packager.new(temp_importmap)

    options = extract_options_for_package(packager, "nonexistent")

    assert_equal({}, options)
  end

  test "extract_existing_pin_options with nonexistent file" do
    packager = Importmap::Packager.new("/nonexistent/path")

    options = extract_options_for_package(packager, "package1")

    assert_nil options
  end

  test "extract_existing_pin_options handles multiple packages in one call" do
    temp_importmap = create_temp_importmap(<<~PINS)
      pin "package1", preload: false
      pin "package2", preload: true
      pin "package3", preload: "custom"
      pin "package4" # no options
    PINS

    packager = Importmap::Packager.new(temp_importmap)

    result = packager.extract_existing_pin_options(["package1", "package2", "package3", "package4", "nonexistent"])

    assert_equal({
      "package1" => { preload: false },
      "package2" => { preload: true },
      "package3" => { preload: "custom" },
      "package4" => {},
      "nonexistent" => {}
    }, result)
  end

  private

  def vendored_source_of(body)
    response = Struct.new(:code, :body).new("200", body)

    Dir.mktmpdir do |vendor_dir|
      packager = Importmap::Packager.new(Rails.root.join("config/importmap.rb"), vendor_path: vendor_dir)
      url = "https://ga.jspm.io/npm:foo@1.0.0/index.js"

      Net::HTTP.stub(:get_response, response) { packager.download("foo", url) }

      File.read(File.join(vendor_dir, "foo.js")).delete_prefix("// foo@1.0.0 downloaded from #{url}\n\n")
    end
  end

  def create_temp_importmap(content)
    temp_file = Tempfile.new(['importmap', '.rb'])
    temp_file.write(content)
    temp_file.close
    temp_file.path
  end

  def extract_options_for_package(packager, package_name)
    result = packager.extract_existing_pin_options(package_name)
    result[package_name]
  end
end
