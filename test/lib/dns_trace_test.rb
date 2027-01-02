require 'test_helper'

class DNSTraceTest < ActiveSupport::TestCase
  A_SERVER = '9.0.0.1'
  B_SERVER = '9.0.0.2'
  RESOLVER = '1.1.1.1'
  SOA = 'example.com. 60 IN SOA ns. host. %d 1 1 1 1'

  test 'follows referrals from the root to the answer' do
    json = trace('a.testing.d53.co', 'A')[:json]

    assert_equal 'NOERROR', json[:status]
    assert_equal '0.0.0.0', json.dig(:answer, 0, :address)
    assert_equal %w[. co d53.co], json[:trace].pluck(:zone)
    assert_equal %i[referral referral answer], json[:trace].pluck(:result)
    assert_equal json[:from], json[:trace].last[:address]
    assert_equal 1, json[:trace].last[:versions].pluck(:serial).uniq.size
  end

  test 'says when a name does not exist' do
    results = trace('nope.d53.co', 'A')
    assert_equal 'NXDOMAIN', results[:json][:status]
    assert_equal :nxdomain, results[:json][:trace].last[:result]
    assert_match 'NXDOMAIN', results[:zone]
  end

  test 'finds the PTR record of an address' do
    json = trace('8.8.8.8', 'PTR')[:json]
    assert_equal 'dns.google', json.dig(:answer, 0, :name)
  end

  test 'asks the zone above for a DS record' do
    json = trace('cloudflare.com', 'DS')[:json]
    assert_equal 'com', json[:trace].last[:zone]
    assert_equal 'DS', json.dig(:answer, 0, :type)
  end

  test 'handles a DS lookup for an alias of the root' do
    root = ->(name, _) {
      name.empty? ? dns_reply : dns_referral('example.com', 'ns.example.com' => A_SERVER)
    }
    with_dns_servers(ROOT => root, A_SERVER => ->(*) { dns_reply(answer: ['www.example.com. 60 IN CNAME .']) }) do
      json = trace('www.example.com', 'DS')[:json]
      assert_equal 'NOERROR', json[:status]
      assert_equal :no_records, json[:trace].last[:result]
    end
  end

  test 'takes the word of the zone above that there are no DS records' do
    reply = ->(*) { dns_reply(authority: ['www.example.com. 60 IN NS ns.www.example.com.']) }
    with_dns_servers(two_servers(reply, reply)) do
      json = trace('www.example.com', 'DS')[:json]
      assert_equal 'NOERROR', json[:status]
      assert_equal :no_records, json[:trace].last[:result]
    end
  end

  test 'keeps an answer that also names the nameservers below' do
    reply = ->(*) {
      dns_reply(
        answer: ['www.example.com. 60 IN A 192.0.2.1'],
        authority: ['www.example.com. 60 IN NS ns.www.example.com.'],
        additional: ['ns.www.example.com. 60 IN A 9.0.0.9']
      )
    }
    with_dns_servers(two_servers(reply, reply)) do |dns|
      assert_equal '192.0.2.1', trace[:json].dig(:answer, 0, :address)
      refute_includes dns.addresses, '9.0.0.9'
    end
  end

  test 'never sends a query to an address that is not public' do
    addresses = %w[
      127.0.0.1 10.0.0.1 169.254.169.254 100.64.0.1 224.0.0.1 ::1 fdaa::3
      fe80::1 ::ffff:10.0.0.1 64:ff9b::a00:1 2002:a00:1::1
    ]
    addresses.each do |address|
      with_dns_servers(ROOT => ->(*) { dns_referral('example.com', 'ns.example.com' => address) }) do |dns|
        json = trace[:json]
        assert_equal 'INCOMPLETE', json[:status], address
        assert_equal :no_answer, json[:stopped]
        assert_equal [:not_public], json[:trace].last[:failures].pluck(:problem), address
        assert_equal [ROOT], dns.addresses, address
      end
    end
  end

  test 'checks the address a nameserver name resolves to' do
    resolver = ->(name, type) {
      dns_reply(answer: type == 'A' ? ["#{name}. 60 IN A 10.0.0.1"] : ["#{name}. 60 IN AAAA fdaa::3"])
    }
    servers = {
      ROOT => ->(*) { dns_referral('example.com', 'ns.example.net' => nil) },
      RESOLVER => resolver
    }
    with_dns_servers(servers) do |dns|
      failures = trace[:json][:trace].last[:failures]
      assert_equal %w[10.0.0.1 fdaa::3], failures.pluck(:address)
      assert_equal [:not_public], failures.pluck(:problem).uniq
      assert_equal [ROOT, RESOLVER], dns.addresses
    end
  end

  test 'only uses a resolved address once, without resolving it again' do
    answers = %w[9.0.0.1 127.0.0.1]
    servers = {
      ROOT => ->(*) { dns_referral('example.com', 'ns.example.net' => nil) },
      RESOLVER => ->(name, _) { dns_reply(answer: ["#{name}. 0 IN A #{answers.shift}"]) },
      A_SERVER => method(:answer)
    }
    with_dns_servers(servers) do |dns|
      assert_equal 'NOERROR', trace[:json][:status]
      assert_equal [ROOT, RESOLVER, A_SERVER], dns.asked.map(&:address)
      assert_equal [53], dns.asked.map(&:port).uniq
    end
  end

  test 'checks addresses when comparing versions' do
    nameservers = { 'ns1.example.com' => A_SERVER, 'ns2.example.com' => '127.0.0.1' }
    with_dns_servers(ROOT => ->(*) { dns_referral('example.com', nameservers) }, A_SERVER => method(:answer)) do |dns|
      versions = trace[:json][:trace].last[:versions]
      assert_equal [nil, :not_public], versions.pluck(:problem)
      assert_equal [ROOT, A_SERVER], dns.addresses
    end
  end

  test 'tries the next nameserver when one fails' do
    {
      timeout: ->(*) { raise Dnsruby::ResolvTimeout },
      unreachable: ->(*) { raise IOError },
      refused: ->(*) { raise Dnsruby::Refused },
      servfail: ->(*) { raise Dnsruby::ServFail },
      notimp: ->(*) { raise Dnsruby::NotImp },
      error: ->(*) { raise Dnsruby::DecodeError }
    }.each do |problem, broken|
      with_dns_servers(two_servers(broken, method(:answer))) do
        json = trace[:json]
        assert_equal 'NOERROR', json[:status], problem
        assert_equal [problem], json[:trace].last[:failures].pluck(:problem)
        assert_equal B_SERVER, json[:from]
      end
    end
  end

  test 'ignores records outside the internet class' do
    wire = Dnsruby::Message.new('www.example.com', 'A').tap { |message|
      message.add_answer(Dnsruby::RR.create('www.example.com. 60 CH A \\# 4 01020304'))
      message.header.aa = true
    }.encode
    broken = ->(*) { Dnsruby::Message.decode(wire) }
    with_dns_servers(two_servers(broken, method(:answer))) do
      json = trace[:json]
      assert_equal 'NOERROR', json[:status]
      assert_equal [:error], json[:trace].last[:failures].pluck(:problem)
    end
  end

  test 'skips nameservers that do not know the zone' do
    {
      'an upward referral' => dns_referral('com', 'a.gtld-servers.net' => '9.0.0.9'),
      'a referral to itself' => dns_referral('example.com', 'ns1.example.com' => A_SERVER),
      'a sideways referral' => dns_referral('other.com', 'ns.other.com' => '9.0.0.9'),
      'an answer from a cache' => dns_reply(answer: ['www.example.com. 60 IN A 9.9.9.9'], aa: false),
      'an empty reply' => dns_reply(aa: false)
    }.each do |kind, reply|
      with_dns_servers(two_servers(->(*) { reply }, method(:answer))) do |dns|
        json = trace[:json]
        assert_equal [:not_authoritative], json[:trace].last[:failures].pluck(:problem), kind
        assert_equal '192.0.2.1', json.dig(:answer, 0, :address), kind
        assert_empty dns.addresses - [ROOT, A_SERVER, B_SERVER], kind
      end
    end
  end

  test 'falls back to IPv6 when IPv4 gives no answer' do
    servers = {
      ROOT => ->(*) { dns_referral('example.com', 'ns1.example.com' => [A_SERVER, '2606:4700::1']) },
      '2606:4700::1' => method(:answer)
    }
    with_dns_servers(servers) do
      json = trace[:json]
      assert_equal 'NOERROR', json[:status]
      assert_equal '2606:4700::1', json[:from]
    end
  end

  test 'tries the first IPv6 address of every server before a second one' do
    nameservers = {
      'ns1.example.com' => %w[9.0.1.1 2606:4700::11 2606:4700::12],
      'ns2.example.com' => %w[9.0.2.1 2606:4700::21 2606:4700::22]
    }
    with_dns_servers(ROOT => ->(*) { dns_referral('example.com', nameservers) }, '2606:4700::11' => method(:answer)) do
      json = trace[:json]
      assert_equal '2606:4700::11', json[:from]
      assert_equal %w[9.0.1.1 2606:4700::21 9.0.2.1], json[:trace].last[:failures].pluck(:address)
    end
  end

  test 'tries every resolved server before a second address of one' do
    addresses = {
      'ns1.example.net' => %w[9.0.1.1 9.0.1.2], 'ns2.example.net' => %w[9.0.2.1 9.0.2.2],
      'ns3.example.net' => [B_SERVER]
    }
    servers = {
      ROOT => ->(*) { dns_referral('example.com', addresses.transform_values { nil }) },
      RESOLVER => ->(name, type) {
        dns_reply(answer: type == 'A' ? addresses[name].map { |address| "#{name}. 60 IN A #{address}" } : [])
      },
      B_SERVER => method(:answer)
    }
    with_dns_servers(servers) do
      json = trace[:json]
      assert_equal B_SERVER, json[:from]
      assert_equal %w[9.0.1.1 9.0.2.1], json[:trace].last[:failures].pluck(:address)
    end
  end

  test 'keeps the steps before a zone that never answers' do
    nameservers = (1..13).to_h { |i| ["ns#{i}.example.com", "9.0.0.#{i}"] }
    with_dns_servers(ROOT => ->(*) { dns_referral('example.com', nameservers) }) do |dns|
      json = trace[:json]
      assert_equal 'INCOMPLETE', json[:status]
      assert_equal %w[. example.com], json[:trace].pluck(:zone)
      assert_equal :referral, json[:trace].first[:result]
      assert_equal DNSTrace::MAX_ATTEMPTS, json[:trace].last[:failures].size
      assert_equal 1 + DNSTrace::MAX_ATTEMPTS, dns.asked.size
    end
  end

  test 'says when a nameserver has no address' do
    servers = {
      ROOT => ->(*) { dns_referral('example.com', (1..50).to_h { |i| ["ns#{i}.example.net", nil] }) },
      RESOLVER => ->(*) { dns_reply(rcode: 'NXDOMAIN') }
    }
    with_dns_servers(servers) do |dns|
      step = trace[:json][:trace].last
      assert_equal DNSTrace::Zone::MAX_NAMESERVERS, step[:nameservers].size
      assert_equal [:no_address], step[:failures].pluck(:problem).uniq
      assert_equal 1 + (2 * DNSTrace::MAX_UNRESOLVED), dns.asked.size
    end
  end

  test 'stops when no root server answers' do
    with_dns_servers({}) do
      results = trace
      assert_equal 'INCOMPLETE', results[:json][:status]
      assert_equal '.', results[:json][:trace].last[:zone]
      refute results.key?(:zone)
    end
  end

  test 'stops when time runs out' do
    with_dns_servers(two_servers(method(:answer), method(:answer))) do |dns|
      with_monotonic_clock(step: 2) do
        json = trace[:json]
        assert_equal :out_of_time, json[:stopped]
        assert_operator dns.asked.size, :<=, 3
      end
    end
  end

  test 'follows an alias into another zone' do
    servers = {
      ROOT => ->(name, _) {
        zone = name.split('.').last(2).join('.')
        dns_referral(zone, "ns.#{zone}" => zone == 'example.com' ? A_SERVER : B_SERVER)
      },
      # The address in the first reply belongs to someone else's zone.
      A_SERVER => ->(*) {
        dns_reply(answer: [
                    'www.example.com. 60 IN CNAME cdn.example.net.', 'cdn.example.net. 60 IN A 192.0.2.66'
                  ])
      },
      B_SERVER => ->(*) { dns_reply(answer: ['cdn.example.net. 60 IN A 192.0.2.1']) }
    }
    with_dns_servers(servers) do
      json = trace[:json]
      assert_equal %w[CNAME A], json[:answer].pluck(:type)
      assert_equal '192.0.2.1', json[:answer].last[:address]
      assert_equal %w[www.example.com www.example.com cdn.example.net cdn.example.net], json[:trace].pluck(:name)
    end
  end

  test 'keeps an alias whose target does not exist' do
    reply = ->(*) { dns_reply(answer: ['www.example.com. 60 IN CNAME gone.example.com.'], rcode: 'NXDOMAIN') }
    with_dns_servers(two_servers(reply, reply)) do
      json = trace[:json]
      assert_equal 'NXDOMAIN', json[:status]
      assert_equal ['gone.example.com'], json[:answer].pluck(:name)
    end
  end

  test 'stops at aliases that go in a circle' do
    reply = ->(name, _) {
      other = name.start_with?('www') ? 'web' : 'www'
      dns_reply(answer: ["#{name}. 60 IN CNAME #{other}.example.com."])
    }
    with_dns_servers(two_servers(reply, reply)) do
      json = trace[:json]
      assert_equal :alias_loop, json[:stopped]
      assert_equal 2, json[:answer].size
    end

    both = ->(*) {
      dns_reply(answer: [
                  'www.example.com. 60 IN CNAME web.example.com.', 'web.example.com. 60 IN CNAME www.example.com.'
                ])
    }
    with_dns_servers(two_servers(both, both)) do
      assert_equal :alias_loop, trace[:json][:stopped]
    end
  end

  test 'stops after too many aliases' do
    reply = ->(name, _) { dns_reply(answer: ["#{name}. 60 IN CNAME a#{name}."]) }
    with_dns_servers(two_servers(reply, reply)) do
      json = trace[:json]
      assert_equal :too_many_aliases, json[:stopped]
      assert_equal DNSTrace::MAX_ALIASES + 1, json[:answer].size
    end
  end

  test 'asks the right nameservers about an alias target in a zone below' do
    parent = ->(name, _) {
      next dns_referral('cdn.example.com', 'ns.cdn.example.com' => B_SERVER) if name.end_with?('cdn.example.com')

      # The address comes from a cache and is out of date.
      dns_reply(answer: [
                  'www.example.com. 60 IN CNAME a.cdn.example.com.', 'a.cdn.example.com. 60 IN A 192.0.2.66'
                ])
    }
    servers = {
      ROOT => ->(*) { dns_referral('example.com', 'ns.example.com' => A_SERVER) },
      A_SERVER => parent, B_SERVER => method(:answer)
    }
    with_dns_servers(servers) do
      json = trace[:json]
      assert_equal ['192.0.2.1'], json[:answer].pluck(:address).compact
      assert_equal %w[. example.com example.com cdn.example.com], json[:trace].pluck(:zone)
    end
  end

  test 'tries every server before a second address of one' do
    nameservers = {
      'ns1.example.com' => %w[9.0.1.1 9.0.1.2 2606:4700::1 2606:4700::2],
      'ns2.example.com' => [B_SERVER, '2606:4700::3']
    }
    with_dns_servers(ROOT => ->(*) { dns_referral('example.com', nameservers) }, B_SERVER => method(:answer)) do
      json = trace[:json]
      assert_equal B_SERVER, json[:from]
      assert_equal %w[9.0.1.1 2606:4700::3], json[:trace].last[:failures].pluck(:address)
    end
  end

  test 'stops after too many delegations' do
    name = "#{'a.' * 60}example.com"
    depth = 1
    deeper = ->(*) {
      depth += 1
      zone = name.split('.').last(depth).join('.')
      dns_referral(zone, "ns.#{zone}" => A_SERVER)
    }
    with_dns_servers(ROOT => deeper, A_SERVER => deeper) do
      json = trace(name, 'A')[:json]
      assert_equal :too_many_steps, json[:stopped]
      assert_equal DNSTrace::MAX_STEPS, json[:trace].size
    end
  end

  test 'limits how many queries a trace sends' do
    with_dns_servers(ROOT => method(:answer)) do |dns|
      client = DNSTrace::Client.new
      error = assert_raises(DNSTrace::Stopped) do
        100.times { client.ask(ROOT, 'example.com', 'A') }
      end
      assert_equal :too_many_steps, error.reason
      assert_equal DNSTrace::Client::MAX_QUERIES, dns.asked.size
    end
  end

  test 'notices nameservers with different versions of the zone' do
    servers = two_servers(->(name, type) { answer(name, type, serial: 1) }, ->(name, type) { answer(name, type, serial: 2) })
    with_dns_servers(servers) do
      assert_equal [1, 2], trace[:json][:trace].last[:versions].pluck(:serial)
    end
  end

  test 'an SOA behind an alias is not a version of the zone' do
    broken = ->(name, type) {
      next answer(name, type) unless type == 'SOA'

      dns_reply(answer: [
                  'example.com. 60 IN CNAME other.example.com.', 'other.example.com. 60 IN SOA ns. host. 9 1 1 1 1'
                ])
    }
    with_dns_servers(two_servers(broken, method(:answer))) do
      json = trace[:json]
      assert_equal 'NOERROR', json[:status]
      assert_equal [:not_authoritative, nil], json[:trace].last[:versions].pluck(:problem)
    end
  end

  test 'reads the version of a zone with an alias at its top' do
    both = ->(name, type) {
      next answer(name, type) unless type == 'SOA'

      dns_reply(answer: ['example.com. 60 IN CNAME example.net.', format(SOA, 9)])
    }
    with_dns_servers(two_servers(both, method(:answer))) do
      assert_equal [9, 7], trace[:json][:trace].last[:versions].pluck(:serial)
    end
  end

  test 'compares versions over IPv6 when IPv4 gives no answer' do
    nameservers = { 'ns1.example.com' => [A_SERVER, '2606:4700::1'], 'ns2.example.com' => B_SERVER }
    servers = {
      ROOT => ->(*) { dns_referral('example.com', nameservers) },
      '2606:4700::1' => method(:answer), B_SERVER => method(:answer)
    }
    with_dns_servers(servers) do
      assert_equal [7, 7], trace[:json][:trace].last[:versions].pluck(:serial)
    end
  end

  test 'runs one at a time and never waits' do
    with_dns_servers(ROOT => ->(*) { assert_raises(DNSTrace::Busy) { trace } && answer('www.example.com', 'A') }) do |dns|
      assert_equal 'NOERROR', trace[:json][:status]
      assert_equal 1, dns.asked.size
    end
  end

  test 'lets the next trace run after an error' do
    with_dns_servers(ROOT => ->(*) { raise ArgumentError }) do
      2.times { assert_raises(ArgumentError) { trace } }
    end
    refute_predicate DNSTrace::RUNNING, :locked?
  end

  test 'records the duration' do
    lookup = DNSTrace.new
    with_dns_servers({}) { lookup.run('example.com', 'A') }
    assert_operator lookup.duration, :>=, 0
    refute lookup.dnssec_failed
  end

  private

  def trace(domain = 'www.example.com', type = 'A')
    DNSTrace.new.run(domain, type)
  end

  def answer(name, type, serial: 7)
    return dns_reply(answer: [format(SOA, serial)]) if type == 'SOA'

    dns_reply(answer: ["#{name}. 60 IN A 192.0.2.1"])
  end

  def two_servers(first, second)
    nameservers = { 'ns1.example.com' => A_SERVER, 'ns2.example.com' => B_SERVER }
    {
      ROOT => ->(*) { dns_referral('example.com', nameservers) },
      A_SERVER => first, B_SERVER => second
    }
  end
end
