# Stands in for nameservers that no live server can be counted on to imitate.
# Each address has a block that builds its reply to a name and type. Any other
# address never answers.
class FakeDNS
  Query = Data.define(:address, :name, :type, :port)

  attr_reader :queries

  def initialize(servers)
    @servers = servers
    @queries = Queue.new
  end

  def asked = Array.new(queries.size) { queries.pop }.each { |query| queries << query }
  def addresses = asked.map(&:address).uniq

  def resolver(options)
    dns = self
    Object.new.tap do |resolver|
      resolver.define_singleton_method(:send_message) do |message|
        dns.reply(options, message)
      end
    end
  end

  def reply(options, message)
    question = message.question.first
    name = question.qname.to_s
    type = question.qtype.to_s
    queries << Query.new(options[:nameserver], name, type, options[:port])
    server = @servers[options[:nameserver]] or raise Dnsruby::ResolvTimeout

    server.call(name, type).tap do |response|
      if response.rcode == 'NXDOMAIN'
        error = Dnsruby::NXDomain.new
        error.response = response
        raise error
      end
    end
  end

  module Helpers
    ROOT = '198.41.0.4'

    def with_dns_servers(servers)
      dns = FakeDNS.new(servers)
      Dnsruby::Resolver.define_singleton_method(:new) { |options| dns.resolver(options) }
      yield dns
    ensure
      Dnsruby::Resolver.singleton_class.remove_method(:new)
    end

    def dns_reply(answer: [], authority: [], additional: [], rcode: 'NOERROR', aa: true)
      Dnsruby::Message.new('example.com', 'A').tap do |message|
        message.header.rcode = rcode
        message.header.aa = aa
        answer.each { |text| message.add_answer(Dnsruby::RR.create(text)) }
        authority.each { |text| message.add_authority(Dnsruby::RR.create(text)) }
        additional.each { |text| message.add_additional(Dnsruby::RR.create(text)) }
      end
    end

    # Points to nameservers, given as `{ name => address or nil }`.
    def dns_referral(zone, nameservers)
      glue = nameservers.compact.flat_map do |name, addresses|
        Array(addresses).map do |address|
          "#{name}. 60 IN #{address.include?(':') ? 'AAAA' : 'A'} #{address}"
        end
      end
      dns_reply(
        authority: nameservers.keys.map { |name| "#{zone}. 60 IN NS #{name}." },
        additional: glue, aa: false
      )
    end
  end
end

ActiveSupport::TestCase.include FakeDNS::Helpers
