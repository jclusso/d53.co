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

  def answer_state_text(answer, key)
    t(
      "queries.states.#{answer.state}.#{key}",
      domain: answer.domain, type: answer.type,
      server: answer.server, server_ip: answer.server_ip,
      target: answer.alias_target
    )
  end
end
