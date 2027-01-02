require 'test_helper'

class Query::RecordTest < ActiveSupport::TestCase
  test 'every type ends with its ttl' do
    field = record('A', address: '1.2.3.4').fields.last
    assert_equal 'TTL', field.label
    assert_equal [300], field.values
    assert_equal :duration, field.format
  end

  test 'addresses look up ptr and names look up a' do
    assert_equal 'PTR', field(record('AAAA', address: '::1'), 'Address').lookup
    assert_equal 'A', field(record('NS', name: 'ns.d53.co'), 'Host').lookup
  end

  test 'a root name explains itself and has no lookup' do
    host = field(record('MX', exchange: '', preference: 0), 'Host')
    assert_equal ['.'], host.values
    assert_equal 'does not accept mail', host.note
    assert_nil host.lookup
  end

  test 'srv sorts by priority then the heaviest weight' do
    records = [[10, 5], [0, 1], [10, 60]].map do |priority, weight|
      record('SRV', priority: priority, weight: weight)
    end
    assert_equal(
      [[0, -1], [10, -60], [10, -5]], records.map(&:sort_key).sort
    )
  end

  test 'caa reads the names older queries used' do
    fields = record('CAA', flags: 128, tag: 'issue', value: 'd53.co').fields
    assert_equal [[128], ['issue'], ['d53.co']], fields.first(3).map(&:values)
    assert_equal 'critical', fields.first.note
  end

  test 'soa contact is an email address' do
    {
      'dns.d53.co' => 'dns@d53.co',
      'first\.last.d53.co' => 'first.last@d53.co',
      'dns\\\\.d53.co' => 'dns\\@d53.co',
      'dns\195.d53.co' => 'dns\195@d53.co',
      '.' => '.'
    }.each do |rname, contact|
      soa = record('SOA', mname: 'ns.d53.co', rname: rname)
      assert_equal [contact], field(soa, 'Contact').values
    end
  end

  test 'dnskey drops the line breaks from its key' do
    key = record('DNSKEY', flags: 257, key: "ab\ncd")
    assert_equal ['abcd'], field(key, 'Public key').values
    assert_equal 'key signing key', field(key, 'Flags').note
  end

  test 'naptr looks up the type its flag asks for' do
    { 's' => 'SRV', 'A' => 'A', '' => 'NAPTR' }.each do |flags, type|
      naptr = record('NAPTR', flags: flags, replacement: '_sip._udp.d53.co')
      assert_equal type, field(naptr, 'Replacement').lookup
    end
  end

  test 'https labels its parameters' do
    https = record(
      'HTTPS', priority: 1, target: '.',
               params: {
                 'alpn' => 'h3,h2', 'no-default-alpn' => true,
                 'ipv4hint' => '1.1.1.1,1.0.0.1', 'key99' => 'x'
               }
    )
    assert_equal 'same name', field(https, 'Target').note
    assert_equal ['h3, h2'], field(https, 'Protocols').values
    assert_equal ['yes'], field(https, 'No default protocol').values
    assert_equal %w[1.1.1.1 1.0.0.1], field(https, 'IPv4 hints').values
    assert_equal ['x'], field(https, 'key99').values
  end

  test 'an https alias looks up the same type at its target' do
    https = record('HTTPS', priority: 0, target: 'cdn.d53.co', params: {})
    assert_equal 'HTTPS', field(https, 'Target').lookup
  end

  test 'sshfp and tlsa name their numbers' do
    sshfp = record('SSHFP', algorithm: 4, fingerprint_type: 2, fingerprint: 'ab')
    assert_equal 'Ed25519', field(sshfp, 'Algorithm').note
    tlsa = record('TLSA', usage: 3, selector: 1, matching_type: 9, data: 'ab')
    assert_equal 'DANE-EE', field(tlsa, 'Usage').note
    assert_nil field(tlsa, 'Matching type').note
  end

  test 'a type without its own layout lists what was stored' do
    assert_equal ['RFC8482'], field(record('HINFO', data: 'RFC8482'), 'Data').values
  end

  test 'to_line separates the owner, ttl, type and value with tabs' do
    {
      ['MX', { exchange: 'mx.d53.co', preference: 10 }] => '10 mx.d53.co',
      ['MX', { exchange: '', preference: 0 }] => '0 .',
      ['AAAA', { address: '2606:4700::ABCD' }] => '2606:4700::abcd',
      ['TXT', { strings: ['v=spf1 a', 'b -all'] }] => 'v=spf1 ab -all',
      ['DNSKEY', { flags: 257, protocol: 3, algorithm: 'RSASHA256', key: "ab\ncd", key_tag: 5 }] =>
        '257 3 RSASHA256 abcd 5',
      ['HTTPS', { priority: 1, target: '.', params: { 'alpn' => 'h3,h2', 'no-default-alpn' => true } }] =>
        '1 . alpn=h3,h2 no-default-alpn',
      ['NAPTR', { order: 1, preference: 2, flags: 's', service: 'SIP+D2U', regexp: '', replacement: 'd53.co' }] =>
        '1 2 s SIP+D2U "" d53.co',
      ['CAA', { flag: 0, property_tag: 'issue', property_value: 'ca.org; a=b' }] =>
        '0 issue "ca.org; a=b"'
    }.each do |(type, attributes), value|
      record = record(type, owner: 'd53.co', **attributes)
      assert_equal "d53.co\t300\t#{type}\t#{value}", record.to_line
    end
  end

  test 'to_line stays one line that is safe to print' do
    line = record('TXT', owner: 'd53.co', strings: ["a\nb\t\e[31m\u009bcafé"]).to_line
    assert_equal "d53.co\t300\tTXT\ta\\010b\\009\\027[31m\\194\\155café", line
  end

  private

  def record(type, **attributes)
    Query::Record.new(
      { 'type' => type, 'ttl' => 300 }.merge(attributes.stringify_keys)
    )
  end

  def field(record, label)
    record.fields.find { |field| field.label == label }
  end
end
