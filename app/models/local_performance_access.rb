require "ipaddr"

# The dashboard uses an explicit local network boundary, independent of admin
# privileges. The proxy is trusted only when the operator configures its exact
# peer and the proxy overwrites both client-address headers (not appends them).
class LocalPerformanceAccess
  LOOPBACK = %w[127.0.0.0/8 ::1/128].map { |range| IPAddr.new(range) }.freeze
  PRIVATE = (LOOPBACK + %w[10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 fc00::/7].map { |range| IPAddr.new(range) }).freeze

  def initialize(request, networks: ENV["MELOTRON_PERFORMANCE_LOCAL_NETWORKS"], proxy: ENV["MELOTRON_PERFORMANCE_TRUSTED_PROXY"])
    @request = request
    @networks = LOOPBACK + networks.to_s.split(",").filter_map { |range| private_network(range.strip) }
    @proxy = address(proxy)
    @proxy = nil unless @proxy && PRIVATE.any? { |range| range.include?(@proxy) }
  end

  def allowed?
    peer = address(@request.get_header("REMOTE_ADDR"))
    return false unless peer

    forwarded_for = @request.get_header("HTTP_X_FORWARDED_FOR")
    real_ip = @request.get_header("HTTP_X_REAL_IP")
    return false if @request.get_header("HTTP_FORWARDED").present?
    client = if peer == @proxy
      # A trusted edge must supply one matching IP in both sanitized headers.
      forwarded = address(forwarded_for)
      forwarded if forwarded && forwarded == address(real_ip)
    elsif forwarded_for.present? || real_ip.present?
      nil
    else
      peer
    end
    client && @networks.any? { |network| network.include?(client) }
  end

  private

  def address(value)
    return unless value.is_a?(String) && !value.empty? && value == value.strip && !value.include?("/") && !value.include?("%")
    IPAddr.new(value).native
  rescue IPAddr::Error
    nil
  end

  def private_network(value)
    network = IPAddr.new(value)
    network if PRIVATE.any? { |range| range.include?(network) }
  rescue IPAddr::Error
    nil
  end
end
