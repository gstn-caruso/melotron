class MediaHttpDelivery
  def initialize(request:, cache:)
    @request = request
    @cache = cache
  end

  def serve(path, type: nil)
    headers = { "accept-ranges" => "bytes", "cache-control" => "no-store", "x-content-type-options" => "nosniff" }
    headers["content-type"] = type if type
    status, file_headers, body = Rack::Files.new(nil, headers).serving(Rack::Request.new(@request.env), path.to_s)
    [status, file_headers.except("x-cascade"), response_body(path, status, file_headers, body)]
  end

  private

  def response_body(path, status, headers, body)
    range = headers["content-range"]
    return body unless @request.get? && (status == 200 || (status == 206 && range))

    @cache.file_body(path, body, length: headers["content-length"].to_i, range: range)
  end
end
