# Tells whether an address is an ordinary one on the public internet. Trace
# lookups send packets to addresses that strangers choose, and none of those may
# reach this machine, its private network, or anything else internal.
class PublicAddress
  # https://www.iana.org/assignments/iana-ipv4-special-registry
  RESERVED_V4 = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
    192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15
    198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
  ].map { |range| IPAddr.new(range) }.freeze

  # The only IPv6 range handed out for public use. Loopback, private (fc00::/7),
  # link-local, multicast, IPv4-mapped and NAT64 addresses are all outside it.
  GLOBAL_V6 = IPAddr.new('2000::/3')

  # Parts of that range with a special use. Teredo (in 2001::/23) and 6to4
  # (2002::/16) carry an IPv4 address inside, which could be a private one.
  RESERVED_V6 = %w[
    2001::/23 2001:db8::/32 2002::/16 3fff::/20
  ].map { |range| IPAddr.new(range) }.freeze

  def self.allowed?(value)
    # IPAddr also takes ranges and network interface names.
    return false unless value.to_s.match?(/\A[\h.:]+\z/)

    address = IPAddr.new(value)
    if address.ipv4?
      RESERVED_V4.none? { |range| range.include?(address) }
    else
      GLOBAL_V6.include?(address) &&
        RESERVED_V6.none? { |range| range.include?(address) }
    end
  rescue IPAddr::Error
    false
  end
end
