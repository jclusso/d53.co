require 'test_helper'

class DNSLookupTest < ActiveSupport::TestCase
  def test_noerror
    response = dns_lookup.run('d53.co', 'A')
    assert_equal(
      { status: 'NOERROR', from: '1.1.1.1' }, response[:json].except(:answer)
    )
    assert_match 'NOERROR', response[:zone]
  end

  def test_servfail
    response = dns_lookup.run('servfail.testing.d53.co', 'NS')
    assert_equal({ status: 'SERVFAIL', from: '1.1.1.1' }, response[:json])
    assert_match 'SERVFAIL', response[:zone]
  end

  def test_nxdomain
    response = dns_lookup.run('example.invalid', 'A')
    assert_equal({ status: 'NXDOMAIN', from: '1.1.1.1' }, response[:json])
    assert_match 'NXDOMAIN', response[:zone]
  end

  def test_nxdomain_keeps_the_alias_that_led_there
    response = Dnsruby::Message.new('www.example.com', 'A')
    response.header.rcode = 'NXDOMAIN'
    response.add_answer(
      Dnsruby::RR.create('www.example.com. 300 IN CNAME gone.example.net.')
    )
    error = Dnsruby::NXDomain.new
    error.response = response

    results = with_dns_response(-> { raise error }) do
      dns_lookup.run('www.example.com', 'A')
    end
    assert_equal 'NXDOMAIN', results.dig(:json, :status)
    assert_equal(
      [
        {
          type: 'CNAME', name: 'gone.example.net', owner: 'www.example.com',
          ttl: 300
        }
      ],
      results.dig(:json, :answer)
    )
  end

  def test_timeout
    lookup = DNSLookup.new('1.2.3.4')
    response = lookup.run('timeout.testing.d53.co', 'NS')
    assert_equal({ status: 'TIMEOUT', from: '1.2.3.4' }, response[:json])
    assert_nil response[:zone]
    assert lookup.duration.positive?
  end

  def test_duration
    with_monotonic_clock(step: 0.0125) { dns_lookup.run('d53.co', 'A') }
    assert_in_delta 12.5, dns_lookup.duration
  end

  def test_not_implemented
    response = dns_lookup.run('d53.co', 'ANY')
    assert_equal({ status: 'NOTIMP', from: '1.1.1.1' }, response[:json])
    assert_match 'NOTIMP', response[:zone]
  end

  def test_refused
    # an authoritative server that refuses names it doesn't serve
    response = DNSLookup.new('216.239.32.10').run('d53.co', 'A')
    assert_equal({ status: 'REFUSED', from: '216.239.32.10' }, response[:json])
    assert_match 'REFUSED', response[:zone]
  end

  def test_other_error
    response = dns_lookup.run("#{'a' * 70}.com", 'A')
    assert_equal({ status: 'OTHER ERROR', from: '1.1.1.1' }, response[:json])
  end

  def test_a
    response = get_answer('a.testing.d53.co', 'A')
    assert_equal([{ type: 'A', address: '0.0.0.0' }], response[:json])
    assert_match "a.testing.d53.co.\tIN\tA", response[:zone]
  end

  def test_aaaa
    response = get_answer('aaaa.testing.d53.co', 'AAAA')
    assert_equal(
      [{ type: 'AAAA', address: '4149:8F20:F382:F7B2:45:1A0:A38F:34D9' }],
      response[:json]
    )
    assert_match "aaaa.testing.d53.co.\tIN\tAAAA", response[:zone]
  end

  def test_caa
    response = get_answer('caa.testing.d53.co', 'CAA')
    assert_equal(
      [{ type: 'CAA', flag: 0, property_tag: 'issue', property_value: 'd53.co' }],
      response[:json]
    )
    assert_match "caa.testing.d53.co.\tIN\tCAA", response[:zone]
  end

  def test_cert
    response = get_answer('cert.testing.d53.co', 'CERT')
    assert_equal(
      [
        {
          type: 'CERT', algorithm: 'RSASHA256', cert: 'dGhpcy1pcy1hLXRlc3QtY2VydA==',
          certtype: 'PKIX', keytag: 1
        }
      ],
      response[:json]
    )
    assert_match "cert.testing.d53.co.\tIN\tCERT", response[:zone]
  end

  def test_cname
    response = get_answer('cname.testing.d53.co', 'CNAME')
    assert_equal(
      [{ type: 'CNAME', name: 'cnamev.testing.d53.co' }],
      response[:json]
    )
    assert_match "cname.testing.d53.co.\tIN\tCNAME", response[:zone]
  end

  def test_cname_chain
    answer = dns_lookup.run('www.github.com', 'A').dig(:json, :answer)
    assert_equal(
      [
        { type: 'CNAME', name: 'github.com', owner: 'www.github.com' },
        { type: 'A', owner: 'github.com' }
      ],
      answer.map { |record| record.except(:address, :ttl) }
    )
  end

  def test_dnskey
    response = get_answer('cloudflare.com', 'DNSKEY')
    assert_equal(
      [
        {
          type: 'DNSKEY', algorithm: 'ECDSAP256SHA256', flags: 256,
          key: "oJMRESz5E4gYzS/q6XDrvU1qMPYIjCWzJaOau8XNEZeqCYKD5ar0IRd8KqXX\nFJkqmVfRvMGPmM1x8fGAa2XhSA==",
          key_tag: 34505, protocol: 3
        },
        {
          type: 'DNSKEY', algorithm: 'ECDSAP256SHA256', flags: 257,
          key: "mdsswUyr3DPW132mOi8V9xESWE8jTo0dxCjjnopKl+GqJxpVXckHAeF+KkxL\nbxILfDLUT0rAK9iUzy1L53eKGQ==",
          key_tag: 2371, protocol: 3
        }
      ],
      response[:json]
    )
    assert_match "cloudflare.com.\tIN\tDNSKEY", response[:zone]
  end

  def test_ds
    response = get_answer('cloudflare.com', 'DS')
    assert_equal(
      [
        {
          type: 'DS', algorithm: 'ECDSAP256SHA256',
          digest: '32996839a6d808afe3eb4a795a0e6a7a39a76fc52ff228b22b76f6d63826f2b9',
          digest_type: 'SHA-256', key_tag: 2371
        }
      ],
      response[:json]
    )
    assert_match "cloudflare.com.\tIN\tDS", response[:zone]
  end

  def test_hinfo
    response = DNSLookup.new('8.8.8.8').run('cloudflare.com', 'ANY')
    assert_equal(
      [{ type: 'HINFO', data: 'RFC8482' }],
      remove_dynamic(response.dig(:json, :answer))
    )
    assert_match "cloudflare.com.\tIN\tANY", response[:zone]
  end

  def test_https
    response = get_answer('cloudflare.com', 'HTTPS')
    assert_equal(
      [
        {
          type: 'HTTPS', priority: 1, target: '.',
          params: {
            'alpn' => 'h3,h2', 'ipv4hint' => '104.16.132.229,104.16.133.229',
            'ipv6hint' => '2606:4700::6810:84e5,2606:4700::6810:85e5'
          }
        }
      ],
      response[:json]
    )
    assert_match "cloudflare.com.\tIN\tHTTPS", response[:zone]
  end

  def test_https_param_without_a_value
    response = Dnsruby::Message.new('example.com', 'HTTPS')
    response.add_answer(
      Dnsruby::RR.create('example.com. 300 IN HTTPS 1 . alpn=h3 no-default-alpn')
    )
    results = with_dns_response(-> { response }) do
      dns_lookup.run('example.com', 'HTTPS')
    end
    assert_equal(
      { 'alpn' => 'h3', 'no-default-alpn' => true },
      results.dig(:json, :answer, 0, :params)
    )
  end

  def test_mx
    response = get_answer('mx.testing.d53.co', 'MX')
    assert_equal(
      [{ type: 'MX', exchange: 'mxv.testing.d53.co', preference: 0 }],
      response[:json]
    )
    assert_match "mx.testing.d53.co.\tIN\tMX", response[:zone]
  end

  def test_naptr
    response = get_answer('sip2sip.info', 'NAPTR')
    assert_includes(
      response[:json],
      {
        type: 'NAPTR', order: 5, preference: 100, flags: 's',
        service: 'SIPS+D2T', regexp: '', replacement: '_sips._tcp.sip2sip.info'
      }
    )
    assert_match "sip2sip.info.\tIN\tNAPTR", response[:zone]
  end

  def test_ns
    response = get_answer('d53.co', 'NS')
    assert_equal(
      [
        { type: 'NS', name: 'ns1.opticgrid.com' },
        { type: 'NS', name: 'ns2.opticgrid.com' }
      ],
      response[:json]
    )
    assert_match "d53.co.\tIN\tNS", response[:zone]
  end

  def test_ptr_domain
    response = get_answer('ptr.testing.d53.co', 'PTR')
    assert_equal(
      [{ type: 'PTR', name: 'ptrv.testing.d53.co' }],
      response[:json]
    )
    assert_match "ptr.testing.d53.co.\tIN\tPTR", response[:zone]
  end

  def test_ptr_ip
    response = get_answer('8.8.4.4', 'PTR')
    assert_equal([{ type: 'PTR', name: 'dns.google' }], response[:json])
    assert_match "4.4.8.8.in-addr.arpa.\tIN\tPTR", response[:zone]
  end

  def test_ptr_ipv6
    response = get_answer('2001:4860:4860::8888', 'PTR')
    assert_equal([{ type: 'PTR', name: 'dns.google' }], response[:json])
    assert_match(
      "8.8.8.8.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.6.8.4.0.6.8.4.1.0.0.2.ip6.arpa.\tIN\tPTR",
      response[:zone]
    )
  end

  def test_soa
    response = get_answer('d53.co', 'SOA')
    assert_equal(
      [
        {
          type: 'SOA', expire: 604800, minimum: 1800,
          mname: 'ns1.opticgrid.com', refresh: 10000, retry: 2400,
          rname: 'dns.cloudflare.com'
        }
      ],
      response[:json]
    )
    assert_match "d53.co.\tIN\tSOA", response[:zone]
  end

  def test_srv
    response = get_answer('_xmpp-server._tcp.jabber.org', 'SRV')
    assert_equal(
      [
        {
          type: 'SRV', priority: 30, weight: 30, port: 5269,
          target: 'scarlet.jabber.org'
        }
      ],
      response[:json]
    )
    assert_match "_xmpp-server._tcp.jabber.org.\tIN\tSRV", response[:zone]
  end

  def test_sshfp
    response = get_answer('freefall.freebsd.org', 'SSHFP')
    assert_includes(
      response[:json],
      {
        type: 'SSHFP', algorithm: 4, fingerprint_type: 2,
        fingerprint: 'a09ec5297e544c158fe029dcb2bb1a21bd496df6edab328e3189e2de854b028d'
      }
    )
    assert_match "freefall.freebsd.org.\tIN\tSSHFP", response[:zone]
  end

  def test_svcb
    response = get_answer('_dns.resolver.arpa', 'SVCB')
    record = response[:json].find { |answer| answer[:priority] == 1 }
    assert_equal 'one.one.one.one', record[:target]
    assert_equal '/dns-query{?dns}', record[:params]['dohpath']
    assert_match "_dns.resolver.arpa.\tIN\tSVCB", response[:zone]
  end

  def test_tlsa
    response = get_answer('_25._tcp.mail.ietf.org', 'TLSA')
    assert_equal(
      [
        {
          type: 'TLSA', usage: 3, selector: 1, matching_type: 1,
          data: '38a88126a15ae8e643ce9447c3ce9a874ea0e05255d07ee12227809edbe5c7f1'
        }
      ],
      response[:json]
    )
    assert_match "_25._tcp.mail.ietf.org.\tIN\tTLSA", response[:zone]
  end

  # Each value holds "café" followed by a byte that isn't valid UTF-8.
  def test_text_outside_ascii
    text = "caf\xC3\xA9\xFF".b
    string = [text.bytesize].pack('C') + text
    {
      'TXT' => string,
      'CAA' => "\x00\x05issue".b + text,
      'URI' => [1, 1].pack('nn') + text,
      'HINFO' => string + string,
      'NAPTR' => [1, 1].pack('nn') + (string * 3) + "\x00".b
    }.each do |type, data|
      results = with_dns_response(-> { wire_response(type, data) }) do
        dns_lookup.run('d53.co', type)
      end
      assert_includes results.to_json, "café\uFFFD", type
      assert_includes results[:zone], "d53.co.\t60\tIN\t#{type}", type
    end
  end

  def test_txt_character_split_between_strings
    data = ["caf\xC3".b, "\xA9 \xE2\x82".b, "\xAC \xC3".b].map do |string|
      [string.bytesize].pack('C') + string
    end.join
    results = with_dns_response(-> { wire_response('TXT', data) }) do
      dns_lookup.run('d53.co', 'TXT')
    end
    assert_equal ['caf', 'é ', "€ \uFFFD"], results.dig(:json, :answer, 0, :strings)
  end

  def test_binary_cert
    data = [1, 1, 8].pack('nnC') + "\x30\x82\xFF".b
    results = with_dns_response(-> { wire_response('CERT', data) }) do
      dns_lookup.run('d53.co', 'CERT')
    end
    assert_equal 'MIL/', results.dig(:json, :answer, 0, :cert)
  end

  def test_txt
    response = get_answer('txt.testing.d53.co', 'TXT')
    assert_equal([{ type: 'TXT', strings: ['test-text'] }], response[:json])
    assert_match "txt.testing.d53.co.\tIN\tTXT", response[:zone]
  end

  def test_uri
    response = get_answer('uri.testing.d53.co', 'URI')
    assert_equal(
      [{ type: 'URI', priority: 0, target: 'uriv.testing.d53.co', weight: 0 }],
      response[:json]
    )
    assert_match "uri.testing.d53.co.\tIN\tURI", response[:zone]
  end

  def test_dnssec_success
    response = get_answer('dnssec-tools.org', 'A')
    assert response[:json].any? { |a| a[:type] == 'A' }
    refute dns_lookup.dnssec_failed
  end

  def test_dnssec_failure
    response = get_answer('dnssec-failed.org', 'A')
    assert response[:json].any? { |a| a[:type] == 'A' }
    assert dns_lookup.dnssec_failed
  end

  private

  def dns_lookup
    @dns_lookup ||= DNSLookup.new('1.1.1.1')
  end

  def get_answer(domain, type)
    response = dns_lookup.run(domain, type)
    { json: remove_dynamic(response.dig(:json, :answer)), zone: response[:zone] }
  end

  # A response decoded from the bytes a server sends, since that is where
  # dnsruby leaves strings in binary.
  def wire_response(type, data)
    query = Dnsruby::Message.new('d53.co', type).encode
    answer = [0xC00C, Dnsruby::Types.new(type).code, 1, 60, data.bytesize]
    header = query[0, 2] + [0x8180, 1, 1, 0, 0].pack('n5')
    Dnsruby::Message.decode(
      header + query[12..] + answer.pack('nnnNn') + data
    )
  end

  def remove_dynamic(fields)
    fields.map { |answer| answer.except(:owner, :ttl, :serial) }
  end
end
