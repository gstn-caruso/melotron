require "uri"
require "ipaddr"
require "resolv"

class StremioEndpoint
  PRIVATE_V4 = %w[0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/3].map { IPAddr.new(it) }.freeze
  PRIVATE_V6 = %w[2001::/23 2001:db8::/32 2002::/16 3fff::/20].map { IPAddr.new(it) }.freeze
  GLOBAL_V6 = IPAddr.new("2000::/3")

  def self.parse(value)
    return unless value.is_a?(String) && value.bytesize <= 2048 && value.ascii_only?

    uri = URI.parse(value)
    return unless uri.is_a?(URI::HTTPS) && uri.port == 443 && !uri.userinfo && !uri.fragment && !uri.query
    return unless uri.host&.match?(/\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}\z/i)
    return if uri.host.match?(/\.(?:localhost|local|internal|test|invalid|onion|home|lan)\z/i)
    return if uri.path.include?("%") || uri.path.split("/").intersect?(%w[. ..])

    uri
  rescue URI::InvalidURIError
    nil
  end

  def self.public_ip?(value)
    ip = IPAddr.new(value)
    ip.ipv4? ? PRIVATE_V4.none? { it.include?(ip) } : GLOBAL_V6.include?(ip) && PRIVATE_V6.none? { it.include?(ip) }
  rescue IPAddr::InvalidAddressError
    false
  end

  def self.public_addresses(host)
    addresses = Resolv.getaddresses(host)
    addresses if addresses.any? && addresses.all? { public_ip?(it) }
  end

  def self.origin(uri)
    "https://#{uri.host.downcase}"
  end
end
