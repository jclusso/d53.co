# The address to count a visitor's lookups under.
#
# Visitors reach the app through Cloudflare and then Fly. Fly ends
# X-Forwarded-For with the app's own address, which makes `request.remote_ip`
# the same for everyone. It also sets Fly-Client-IP to whoever connected to it,
# replacing any value the client sent. CF-Connecting-IP is only believed when
# that was Cloudflare, since anyone else can send it.
class ClientAddress
  # https://www.cloudflare.com/ips. Visitors arriving from a range missing here
  # share the limit of the Cloudflare server they came through.
  CLOUDFLARE_RANGES = %w[
    173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22
    141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20
    197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13
    104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
    2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32
    2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32
  ].map { |range| IPAddr.new(range) }.freeze

  def initialize(request)
    @request = request
  end

  # An IPv6 visitor usually controls a whole /64, so it counts as one address.
  def to_s
    address = forwarded_by_cloudflare || connecting_address
    address = address.mask(64) if address.ipv6?
    address.to_s
  end

  private

  def connecting_address
    @connecting_address ||= IPAddr.new(
      @request.headers['Fly-Client-IP'].presence || @request.remote_ip
    )
  end

  def forwarded_by_cloudflare
    return unless CLOUDFLARE_RANGES.any? { _1.include?(connecting_address) }

    visitor = @request.headers['CF-Connecting-IP'].presence
    IPAddr.new(visitor) if visitor
  end
end
