# Several lookups made for one page and kept together.
# == Schema Information
#
# Table name: query_groups
#
#  id         :uuid             not null, primary key
#  domain     :string           not null
#  duration   :integer
#  kind       :string           not null
#  server     :string
#  type       :string
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  session_id :string
#
# Indexes
#
#  index_query_groups_on_session_id_and_created_at  (session_id,created_at DESC)
#
class QueryGroup < ApplicationRecord
  include SessionHistory

  self.inheritance_column = 'kind'

  # Waiting on a server that never answers takes 5 seconds, or twice that when a
  # failed lookup is tried again without DNSSEC validation.
  TIMEOUT = 6

  has_many :queries, dependent: :delete_all

  validates_presence_of :domain

  # Adds a copy of the query for each set of attributes that should differ.
  def build_queries(query, variations)
    shared = query.slice(:domain, :type, :server, :session_id)
    queries.build(variations.map { |attributes| shared.merge(attributes) })
  end

  # Looks up every query at once and saves them. Only DNS runs in the threads,
  # on copies, so none of them uses a database connection and one that is still
  # waiting when time runs out can't change what gets saved.
  def look_up!
    started_at = Time.monotonic_now
    threads = queries.map do |query|
      Thread.new(query.dup) do |copy|
        # Keeps development from reloading the code while a thread runs it.
        Rails.application.executor.wrap { copy.do_dns_lookup! }
      end.tap do |thread|
        thread.report_on_exception = false
      end
    end
    queries.zip(threads) do |query, thread|
      finish(query, thread, started_at + TIMEOUT)
    end
    self.duration = (Time.monotonic_now - started_at) * 1000
    save!
  end

  # A group is its own answer to an API request.
  def answer = self

  private

  def finish(query, thread, deadline)
    if thread.join([deadline - Time.monotonic_now, 0].max)
      query.attributes = thread.value.slice(:results, :duration, :dnssec_failed)
    else
      query.fail_dns_lookup('TIMEOUT', duration: TIMEOUT * 1000)
    end
  rescue StandardError => e
    Bugsnag.notify(e)
    query.fail_dns_lookup('OTHER ERROR')
  end
end
