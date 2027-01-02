module ApiGuidesHelper
  # Types whose JSON has the same keys share a line.
  def api_record_keys
    keys = Query::Record::TextLine::VALUE_KEYS.slice(*Query::TYPES)
    keys.keys.group_by { |type| keys[type] }.
      to_h { |names, types| [types.join(', '), names.join(', ')] }
  end
end
