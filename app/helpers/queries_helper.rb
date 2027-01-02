module QueriesHelper
  # Rounds down to the two largest units, and never shows seconds next to
  # minutes: 13493 becomes `3 hr 44 min` and 299 becomes `4 min`.
  def readable_duration(seconds)
    return "#{seconds} sec" if seconds < 60

    days, rest = seconds.divmod(1.day.to_i)
    hours, rest = rest.divmod(1.hour.to_i)
    counts = { 'day'.pluralize(days) => days, 'hr' => hours, 'min' => rest / 60 }
    counts.drop_while { |_, count| count.zero? }.first(2).
      reject { |_, count| count.zero? }.
      map { |unit, count| "#{count} #{unit}" }.join(' ')
  end

  # Servers can return names that can't be looked up here, such as the ones with
  # a slash in delegated reverse zones. Those get no link.
  def follow_up_path(type, name, server:)
    return unless type

    query = Query.new(type: type, domain: name, server: server)
    return unless query.valid? && query.domain == name.downcase

    redirect_path(query.redirect_params)
  end

  # Authoritative servers can't be asked for every type, so those go to the
  # default server.
  def all_records_params(query)
    params = query.redirect_params.merge(type: 'all')
    query.authoritative? ? params.except(:server) : params
  end

  # An alias isn't one of the records that were asked for.
  def record_count(answer)
    count = (answer.records - answer.aliases).size
    count.zero? ? 'None' : pluralize(count, 'record')
  end

  def comparison_summary(comparison)
    answered = comparison.answers.size - comparison.failures.size
    if comparison.variants.many?
      "These servers gave #{comparison.variants.size} different answers"
    elsif answered < 2
      answered.zero? ? 'No server answered' : 'Only one server answered'
    elsif comparison.failures.any?
      "All #{answered} servers that answered agree"
    else
      "All #{answered} servers agree"
    end
  end

  # Where to go on a page of every type to see what came back for one of them.
  def overview_anchor(answer)
    if answer.failed?
      "failed-#{answer.state}"
    elsif (answer.records - answer.aliases).any?
      answer.type.downcase
    end
  end

  def comparison_anchor(comparison, answer)
    return 'failed' if answer.failed?

    "answer-#{comparison.variant_number(answer)}"
  end

  # Names of lookups, each linked to its own page.
  def lookup_links(answers, name)
    to_sentence(
      answers.map do |answer|
        link_to answer.public_send(name), answer.query,
                class: 'underline hover:no-underline outline-lime-500 outline-offset-2 focus-visible:outline-2'
      end
    )
  end

  def answer_state_text(answer, key)
    t(
      "queries.states.#{answer.state}.#{key}",
      domain: answer.domain, type: answer.type,
      server: answer.server, server_ip: answer.server_ip,
      target: answer.alias_target,
      zone: zone_label(answer.trace&.last_zone)
    )
  end

  def trace_result_text(step)
    t(
      "queries.trace.results.#{step.result}",
      server: "#{step.server} (#{step.address})", name: step.name,
      type: step.type, target: step.target
    )
  end

  def trace_problem_text(step, problem)
    t("queries.trace.problems.#{problem}", zone: zone_label(step.zone))
  end

  def trace_failure_text(step, failure)
    address = failure.to_h[:address]
    server = address ? "#{failure.server} (#{address})" : failure.server
    "#{server} #{trace_problem_text(step, failure.problem)}."
  end

  def trace_versions_text(step)
    t("queries.trace.versions.#{step.consistency}", serial: step.serials.first)
  end

  # The root zone's name is a lone dot, which is easy to miss.
  def zone_label(zone)
    zone == '.' ? 'the root' : zone
  end
end
