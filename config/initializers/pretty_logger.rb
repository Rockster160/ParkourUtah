# The gem's logger never rotates; this one rotates at 20MB, keeping the current file and 4 old ones.
::PrettyLogger.module_eval do
  def self.instance
    @instance ||= ::ActiveSupport::Logger.new("log/custom.log", 5, 20.megabytes)
  end
end

# Override default from PrettyLogger
::PrettyLogger::RequestLogger.class_eval do
  def log_request(extra_text=nil)
    info([
      "#{pretty_user} #{pretty_method} #{pretty_path} #{extra_text}",
      params.blank? ? nil : truncate(pretty_message(params)),
    ].compact.join("\n"))
  end

  # The exceptions app re-runs a failed request as "GET /404" (or /500), stashing the original
  # method and path in these headers, so a missing page would otherwise log as "/404".
  def pretty_method
    original_method = request.get_header("action_dispatch.original_request_method")
    (original_method || request.method).upcase
  end

  def pretty_path
    original_path = request.get_header("action_dispatch.original_path")
    return request.path if original_path.nil?

    "#{original_path} #{colorize(:red, request.path.delete_prefix("/"))}"
  end

  def pretty_user
    return colorize(:grey, "[?]") unless current_user.present?

    case current_user.id
    when 4 then colorize(:rocco, "[Me]")
    when 2 then colorize(:maroon, "[Ryan]")
    when 1022 then colorize(:pink, "[Sarah]")
    when 33529 then colorize(:gold, "[Chris]")
    else colorize(:olive, "[#{current_user.id}]")
    end
  end
end
