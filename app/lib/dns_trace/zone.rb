# A zone and the nameservers the zone above it points to.
class DNSTrace::Zone
  Nameserver = Data.define(:name, :addresses) do
    def to_s = name.to_s
  end

  # https://www.internic.net/domain/named.root
  ROOT_SERVERS = {
    'a' => %w[198.41.0.4 2001:503:ba3e::2:30],
    'b' => %w[170.247.170.2 2801:1b8:10::b],
    'c' => %w[192.33.4.12 2001:500:2::c],
    'd' => %w[199.7.91.13 2001:500:2d::d],
    'e' => %w[192.203.230.10 2001:500:a8::e],
    'f' => %w[192.5.5.241 2001:500:2f::f],
    'g' => %w[192.112.36.4 2001:500:12::d0d],
    'h' => %w[198.97.190.53 2001:500:1::53],
    'i' => %w[192.36.148.17 2001:7fe::53],
    'j' => %w[192.58.128.30 2001:503:c27::2:30],
    'k' => %w[193.0.14.129 2001:7fd::1],
    'l' => %w[199.7.83.42 2001:500:9f::42],
    'm' => %w[202.12.27.33 2001:dc3::35]
  }.freeze
  MAX_NAMESERVERS = 13

  attr_reader :name, :nameservers

  def self.root
    nameservers = ROOT_SERVERS.map do |letter, addresses|
      name = Dnsruby::Name.create("#{letter}.root-servers.net.")
      Nameserver.new(name:, addresses:)
    end
    new(Dnsruby::Name.create('.'), nameservers)
  end

  # Builds a zone from the NS records of a referral and the addresses sent
  # along with them.
  def self.from_referral(records, additional)
    glue = additional.group_by { |record| record.name.to_a }
    nameservers = records.uniq { |record| record.domainname.to_a }.
      first(MAX_NAMESERVERS).map do |record|
        name = record.domainname
        known = glue.fetch(name.to_a, [])
        Nameserver.new(
          name: name,
          addresses: addresses(known, 'A').first(2) + addresses(known, 'AAAA').first(2)
        )
      end
    new(records.first.name, nameservers)
  end

  def self.addresses(records, type)
    records.select { |record| record.type == type && record.klass == 'IN' }.
      map { |record| record.address.to_s.downcase }
  end

  def initialize(name, nameservers)
    @name = name
    @nameservers = nameservers
  end

  def depth = name.to_a.size

  def contains?(other)
    other.to_a.last(depth) == name.to_a
  end
end
