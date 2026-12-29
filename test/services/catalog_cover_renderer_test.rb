require "test_helper"

class CatalogCoverRendererTest < ActiveSupport::TestCase
  test "renders a deterministic original raster cover with portrait geometry" do
    cover = renderer.render
    assert_equal "image/png", cover.content_type
    assert_equal [600, 900], [cover.width, cover.height]
    assert_equal [600, 900], cover.bytes.byteslice(16, 8).unpack("N2")
    assert cover.bytes.start_with?("\x89PNG\r\n\x1A\n".b)
    assert_equal cover, renderer.render
    assert_match(/\A[0-9a-f]{64}\z/, cover.digest)
    assert_not_equal cover.digest, renderer(reference: "item:2").render.digest
  end

  test "uses real square, wide and portrait PNG dimensions for each type" do
    { "album" => [800, 800], "concert" => [960, 540], "video" => [960, 540], "series" => [600, 900], "saga" => [600, 900] }.each do |kind, dimensions|
      cover = renderer(kind: kind, spec: {"palette" => "forest", "motif" => "horizon", "typography" => "bold"}).render
      assert_equal dimensions, [cover.width, cover.height]
      assert_equal dimensions, cover.bytes.byteslice(16, 8).unpack("N2")
    end
  end

  test "escapes title XML and never supplies an attacker-controlled path or markup to the rasterizer" do
    rasterizer = Class.new do
      attr_reader :document, :directory
      def call(input, output, characters:)
        @document = File.read(input)
        @directory = File.dirname(input)
        raise "unexpected paths" unless File.basename(input) == "design.svg" && File.basename(output) == "cover.png" && File.dirname(output) == @directory
        raise CatalogCoverRenderer::Unavailable
      end
    end.new
    assert_raises(CatalogCoverRenderer::Unavailable) { renderer(title: '<script> & "\' <image>', rasterizer: rasterizer).render }
    assert_includes rasterizer.document, "&lt;script&gt;"
    assert_includes rasterizer.document, "&amp;"
    assert_not_includes rasterizer.document, "<script>"
    assert_not_includes rasterizer.document, "<image>"
    assert_not File.exist?(rasterizer.directory), "failed rendering must remove private temporary files"
  end

  test "renders long Unicode text in a bounded frame" do
    title = "Árbol café e\u0301 λ " * 28
    cover = renderer(title: title, kind: "album", spec: {"palette" => "ocean", "motif" => "waves", "typography" => "minimal"}).render
    assert_equal [800, 800], cover.bytes.byteslice(16, 8).unpack("N2")
    assert_operator cover.bytes.bytesize, :<, CatalogCoverRenderer::MAX_OUTPUT
    assert_not_equal renderer(title: "Otro título", kind: "album").render.digest, cover.digest
  end

  test "rejects arbitrary specs, paths, invalid identifiers, formats and excessive text" do
    invalid = [ {kind: "../../movie"}, {reference: "../item"}, {reference: "https://example.test"}, {reference: "\xff".b.force_encoding("UTF-8")}, {year: "2024"}, {year: 0},
      {title: "\n\t"}, {title: "x" * 1201}, {title: "\xff".b.force_encoding("UTF-8")},
      {spec: {"palette" => "url(https://example.test)", "motif" => "orbit", "typography" => "classic"}},
      {spec: {"palette" => "dusk", "motif" => "orbit", "typography" => "classic", "svg" => "<svg/>"}},
      {spec: {"palette" => "dusk", "motif" => "orbit"}}, {spec: nil}, {spec: {palette: "dusk", motif: "orbit", typography: "classic"}} ]
    invalid.each { |changes| assert_raises(CatalogCoverRenderer::Invalid) { renderer(**changes) } }
  end

  test "rejects partial, wrong dimension or oversized raster outputs and removes files" do
    actual = renderer.render.bytes
    [actual.byteslice(0, 32), actual.sub(actual.byteslice(16, 8), [1, 2].pack("N2")), "x" * (CatalogCoverRenderer::MAX_OUTPUT + 1)].each do |bytes|
      directory = nil
      rasterizer = ->(input, output, characters:) {
        directory = File.dirname(input)
        File.binwrite(output, bytes)
      }
      assert_raises(CatalogCoverRenderer::Unavailable) { renderer(rasterizer: rasterizer).render }
      assert_not File.exist?(directory)
    end
  end

  test "does not publish a cover when a visible Unicode character has no font" do
    assert_raises(CatalogCoverRenderer::Unavailable) { renderer(title: "Sin glifo \u{10ffff}").render }
  end

  test "a timed-out raster process is killed and reaped before cleanup" do
    process = Class.new do
      attr_reader :events, :directory
      def initialize = @events = []
      def spawn(*args, out:, **options)
        @events << :spawn
        @directory = File.dirname(out)
        42
      end
      def wait2(pid) = raise(Timeout::Error)
      def kill(signal, pid) = @events << [signal, pid]
      def waitpid(pid) = @events << [:wait, pid]
    end.new
    rasterizer = CatalogCoverRenderer::Rasterizer.new(process: process)
    assert_raises(CatalogCoverRenderer::Unavailable) { renderer(rasterizer: rasterizer).render }
    assert_equal [:spawn, ["KILL", 42], [:wait, 42]], process.events
    assert_not File.exist?(process.directory)
  end

  test "unexpected kill failure never waits indefinitely for the child" do
    process = Class.new do
      attr_reader :events
      def initialize = @events = []
      def spawn(*) = 42
      def wait2(pid) = raise(Timeout::Error)
      def kill(signal, pid)
        @events << [signal, pid]
        raise Errno::EPERM
      end
      def waitpid(pid, flags)
        raise "would wait indefinitely" unless flags == Process::WNOHANG
        @events << [:wait_nonblocking, pid]
        nil
      end
      def detach(pid) = @events << [:detach, pid]
    end.new
    rasterizer = CatalogCoverRenderer::Rasterizer.new(process: process)
    assert_raises(CatalogCoverRenderer::Unavailable) { renderer(rasterizer: rasterizer).render }
    assert_equal [["KILL", 42], [:wait_nonblocking, 42], [:detach, 42]], process.events
  end

  private

  def renderer(**changes)
    CatalogCoverRenderer.new(**{title: "La ciudad del viento", year: 2020, kind: "movie", reference: "item:1",
      spec: {"palette" => "dusk", "motif" => "orbit", "typography" => "classic"}}.merge(changes))
  end
end
