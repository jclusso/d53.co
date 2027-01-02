ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
require 'rails/test_help'
require 'minitest/retry'
Minitest::Retry.use!
require_relative 'support/recorded_dns'
require_relative 'support/fake_dns'

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # For answers no live server can be counted on to keep giving. The response
    # can take the type and server being asked.
    def with_dns_response(response)
      Dnsruby::Resolver.define_singleton_method(:new) do |*, nameserver:, **|
        Object.new.tap do |resolver|
          resolver.define_singleton_method(:query) do |_domain, type|
            response.arity.zero? ? response.call : response.call(type, nameserver)
          end
        end
      end
      yield
    ensure
      Dnsruby::Resolver.singleton_class.remove_method(:new)
    end

    def dns_answer(domain, type, *records)
      Dnsruby::Message.new(domain, type).tap do |message|
        records.each { |text| message.add_answer(Dnsruby::RR.create(text)) }
      end
    end

    # Recorded DNS lookups finish in well under a millisecond, so tests that
    # check a lookup's duration advance the clock by a fixed step per read.
    def with_monotonic_clock(step:)
      original = Time.method(:monotonic_now)
      now = 0.0
      Time.define_singleton_method(:monotonic_now) { now += step }
      yield
    ensure
      Time.define_singleton_method(:monotonic_now, original)
    end
  end
end

module ActionDispatch
  class IntegrationTest
    # The limit counts lookups from every test in this process.
    setup { LimitsLookups::STORE.clear }

    # Forgery protection is off in tests, so nothing is written to the session
    # until a page stores something. Viewing a query stores the last view.
    def start_session
      get query_url(queries(:one))
      session.id.to_s
    end
  end
end
