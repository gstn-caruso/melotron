require "cgi"
require "digest"
require "json"
require "tmpdir"
require "timeout"

# Builds a bounded original raster illustration from a semantic design, never
# an agent-supplied document, resource URL, filename or executable command.
class CatalogCoverRenderer
  class Invalid < StandardError; end
  class Unavailable < StandardError; end

  Artifact = Data.define(:bytes, :digest, :width, :height, :content_type)
  VERSION = 1
  MAX_OUTPUT = 2 * 1024 * 1024
  MAX_TITLE_BYTES = 1200
  PALETTES = {
    "dusk" => %w[#191d35 #48426b #e4aba0 #fff2de],
    "ocean" => %w[#102a3a #236174 #88daca #eefaff],
    "forest" => %w[#172b25 #496249 #d3bd83 #f6f4e6],
    "amber" => %w[#36251f #92512a #efbf65 #fff0d0],
    "mono" => %w[#15171c #484d55 #d6d8db #ffffff],
    "burgundy" => %w[#351d31 #7e3c55 #efb7a0 #fff0dc]
  }.freeze
  MOTIFS = %w[orbit stripes horizon mosaic waves].freeze
  TYPOGRAPHY = {
    "classic" => ["serif", 400], "bold" => ["sans-serif", 700], "minimal" => ["sans-serif", 400]
  }.freeze
  DIMENSIONS = {
    "movie" => [600, 900], "series" => [600, 900], "saga" => [600, 900],
    "album" => [800, 800], "video" => [960, 540], "concert" => [960, 540]
  }.freeze
  PNG_HEADER = "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR".b.freeze
  PNG_END = "\x00\x00\x00\x00IEND\xae\x42\x60\x82".b.freeze

  def initialize(title:, year:, kind:, reference:, spec:, rasterizer: Rasterizer.new)
    raise Invalid unless title.is_a?(String) && title.valid_encoding? && title.bytesize.between?(1, MAX_TITLE_BYTES)
    @title = title.encode(Encoding::UTF_8).gsub(/[\p{Cc}\p{Cf}]/, " ").gsub(/\s+/, " ").strip.freeze
    raise Invalid if @title.empty? || !(year.nil? || (year.is_a?(Integer) && year.between?(1, 9999)))
    raise Invalid unless reference.is_a?(String) && reference.valid_encoding? && reference.ascii_only? && reference.match?(/\A[a-zA-Z0-9:_-]{1,100}\z/)
    raise Invalid unless DIMENSIONS.key?(kind) && spec.is_a?(Hash) && spec.keys.sort_by(&:to_s) == %w[motif palette typography]
    raise Invalid unless PALETTES.key?(spec["palette"]) && MOTIFS.include?(spec["motif"]) && TYPOGRAPHY.key?(spec["typography"])

    @rasterizer = rasterizer
    @year = year
    @width, @height = DIMENSIONS.fetch(kind)
    @palette = PALETTES.fetch(spec["palette"])
    @motif = spec["motif"].dup.freeze
    @typography = TYPOGRAPHY.fetch(spec["typography"])
    @digest = Digest::SHA256.hexdigest(JSON.generate([VERSION, @title, year, kind, reference, spec.values_at("palette", "motif", "typography")])).freeze
  rescue EncodingError
    raise Invalid
  end

  def render
    Dir.mktmpdir("melotron-cover") do |directory|
      input = File.join(directory, "design.svg")
      output = File.join(directory, "cover.png")
      document, characters = design
      File.write(input, document)
      @rasterizer.call(input, output, characters: characters)
      bytes = File.binread(output, MAX_OUTPUT + 1)
      raise Unavailable unless valid_png?(bytes)

      Artifact.new(bytes: bytes.freeze, digest: @digest, width: @width, height: @height, content_type: "image/png")
    end
  rescue SystemCallError, IOError
    raise Unavailable
  end

  private

  def design
    background, middle, accent, ink = @palette
    band = (@height * (@width > @height ? 0.48 : 0.64)).round
    padding = (@width * 0.08).round
    caption = @year ? %(<text x="#{padding}" y="#{@height - 24}" fill="#{accent}" font-family="sans-serif" font-size="18" letter-spacing="3">#{@year}</text>) : ""
    family, weight = @typography
    fontsize, lines = title_layout(band, padding)
    text = lines.each_with_index.map do |line, index|
      %(<text x="#{padding}" y="#{band + fontsize + 24 + index * (fontsize * 1.22).ceil}" fill="#{ink}" font-family="#{family}" font-weight="#{weight}" font-size="#{fontsize}">#{CGI.escapeHTML(line)}</text>)
    end.join
    document = <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="#{@width}" height="#{@height}" viewBox="0 0 #{@width} #{@height}">
        <defs><linearGradient id="tone" x2="1" y2="1"><stop stop-color="#{background}"/><stop offset="1" stop-color="#{middle}"/></linearGradient></defs>
        <rect width="#{@width}" height="#{@height}" fill="#{background}"/>
        <svg x="0" y="0" width="#{@width}" height="#{band}" viewBox="0 0 1000 700" preserveAspectRatio="xMidYMid slice">
          <rect width="1000" height="700" fill="url(#tone)"/>
          #{illustration(accent, middle)}
        </svg>
        <rect x="#{padding}" y="#{band + 14}" width="48" height="3" fill="#{accent}"/>
        #{text}
        #{caption}
      </svg>
    SVG
    [document, lines.join.codepoints.uniq.reject { |codepoint| codepoint == 32 }]
  end

  def illustration(accent, middle)
    offset = @digest[0, 4].to_i(16) % 150
    center = 400 + offset
    case @motif
    when "orbit"
      circles = [110, 190, 270, 350].map { |radius| %(<circle cx="#{center}" cy="350" r="#{radius}" fill="none" stroke="#{accent}" stroke-width="5" opacity="0.7"/>) }.join
      circles + %(<circle cx="#{center + 170}" cy="270" r="34" fill="#{accent}"/><circle cx="#{center}" cy="350" r="65" fill="#{accent}" opacity="0.8"/>)
    when "stripes"
      (0..10).map { |i| %(<path d="M #{i * 125 - 300 + offset} 700 l 460 -700" fill="none" stroke="#{i.odd? ? accent : middle}" stroke-width="#{i.odd? ? 32 : 78}" opacity="0.65"/>) }.join
    when "horizon"
      %(<circle cx="#{center}" cy="290" r="150" fill="#{accent}"/><path d="M0 460 Q250 270 500 455 T1000 390 V700 H0Z" fill="#{middle}"/><path d="M0 550 Q350 420 650 550 T1000 500 V700 H0Z" fill="#{accent}" opacity="0.42"/>)
    when "mosaic"
      (0...8).flat_map { |x| (0...6).map { |y| %(<rect x="#{x * 125 + 8}" y="#{y * 120 + 8}" width="109" height="104" rx="6" fill="#{(x + y + offset).odd? ? accent : middle}" opacity="#{[0.22, 0.45, 0.68][(x * 3 + y + offset) % 3]}"/>) } }.join
    when "waves"
      (0..7).map { |i| %(<path d="M-100 #{80 + i * 95} Q#{center / 2} #{-150 + i * 95} 500 #{80 + i * 95} T1100 #{80 + i * 95}" fill="none" stroke="#{accent}" stroke-width="#{12 + i * 3}" opacity="0.6"/>) }.join
    end
  end

  def title_layout(band, padding)
    available = @height - band - (@year ? 68 : 42)
    max_lines = @width > @height ? 3 : 4
    fontsize = [(@width * 0.095).floor, (available / (max_lines * 1.22)).floor].min
    loop do
      capacity = (@width - 2 * padding) / fontsize.to_f
      lines, remaining = wrapped_lines(capacity, max_lines)
      return [fontsize, lines] if remaining.empty?
      if fontsize <= 30
        last = lines.pop.grapheme_clusters
        last.pop while last.any? && last.sum { |cluster| glyph_width(cluster) } + 1.1 > capacity
        lines << last.join.rstrip + "…"
        return [fontsize, lines]
      end
      fontsize = [fontsize - 3, 30].max
    end
  end

  # Work in whole grapheme clusters. Conservative em estimates protect wide
  # scripts; line wrapping prefers a word boundary but handles unspaced text.
  def wrapped_lines(capacity, max_lines)
    remaining = @title.grapheme_clusters
    lines = []
    while remaining.any? && lines.length < max_lines
      width = 0.0
      take = remaining.take_while { |cluster| (width += glyph_width(cluster)) <= capacity }.size
      take = 1 if take.zero?
      if take < remaining.length && (break_at = remaining.first(take + 1).rindex(" ")) && break_at.positive?
        take = break_at
      end
      lines << remaining.shift(take).join.strip
      remaining.shift while remaining.first == " "
    end
    [lines, remaining]
  end

  def glyph_width(cluster)
    return 0.4 if cluster == " "
    return 0.8 if cluster.match?(/\A[a-z0-9\p{Latin}][\p{M}]*\z/u) && !cluster.match?(/\A[MWmw]/)

    1.15
  end

  def valid_png?(bytes)
    bytes.bytesize.between?(45, MAX_OUTPUT) && bytes.start_with?(PNG_HEADER) && bytes.end_with?(PNG_END) &&
      bytes.byteslice(16, 8).unpack("N2") == [@width, @height]
  end

  # Keep font inspection and FFmpeg process lifetime at the system boundary.
  # A missing glyph (e.g. a language absent from the installation) is an
  # unavailable cover, not a misleading substitute of empty glyph boxes.
  class Rasterizer
    MAX_FONT_LIST = 8 * 1024 * 1024

    def initialize(timeout: 10, process: Process)
      @timeout = timeout
      @process = process
    end

    def call(input, output, characters:)
      fonts = File.join(File.dirname(input), "fonts.txt")
      run!("fc-list", "--format=%{charset}\\n", output: fonts, limit: MAX_FONT_LIST)
      raise Unavailable unless covers?(File.binread(fonts, MAX_FONT_LIST + 1), characters)

      run!("ffmpeg", "-hide_banner", "-nostdin", "-v", "error", "-y", "-protocol_whitelist", "file",
        "-max_alloc", "67108864", "-threads", "1", "-filter_threads", "1", "-f", "image2", "-pattern_type", "none", "-c:v", "librsvg",
        "-i", input, "-map", "0:v:0", "-frames:v", "1", "-map_metadata", "-1", "-c:v", "png", "-threads:v", "1", "-fs", MAX_OUTPUT.to_s,
        "-f", "image2", "-update", "1", output, limit: MAX_OUTPUT)
    end

    private

    def covers?(charsets, characters)
      return false if charsets.bytesize > MAX_FONT_LIST

      remaining = characters.dup
      charsets.scan(/\b[0-9a-f]+(?:-[0-9a-f]+)?\b/) do |range|
        first, last = range.split("-", 2).map { |hex| hex.to_i(16) }
        remaining.reject! { |codepoint| codepoint.between?(first, last || first) }
        return true if remaining.empty?
      end
      remaining.empty?
    end

    def run!(*arguments, output: File::NULL, limit:)
      pid = @process.spawn(*arguments, out: output, err: File::NULL, rlimit_fsize: limit)
      _, status = Timeout.timeout(@timeout) { @process.wait2(pid) }
      raise Unavailable unless status.success?
    rescue Timeout::Error
      terminate(pid)
      raise Unavailable
    end

    def terminate(pid)
      @process.kill("KILL", pid)
      # Even after a successful signal, an uninterruptible child need not exit
      # promptly. Do not turn the rendering deadline into an unbounded wait.
      Timeout.timeout(1) { @process.waitpid(pid) }
    rescue Errno::ECHILD
      nil
    rescue Errno::ESRCH, Timeout::Error
      reap_without_waiting(pid)
    rescue SystemCallError
      # An unexpected signal failure must not block this request. Keep a reaper
      # for a child that is still alive, and fail the render closed.
      reap_without_waiting(pid)
    end

    def reap_without_waiting(pid)
      @process.detach(pid) unless @process.waitpid(pid, Process::WNOHANG)
    rescue Errno::ECHILD
      nil
    end
  end
end
