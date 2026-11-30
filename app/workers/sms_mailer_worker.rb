class SmsMailerWorker
  include Sidekiq::Worker
  include ApplicationHelper
  sidekiq_options :retry => false

  # Twilio's "recipient has opted out / From-To pair violates a blacklist rule" code.
  BLACKLIST_ERROR_CODE = 21610
  # Twilio codes meaning the number itself can never receive a text: 21211 is an invalid
  # "To" number, 21614 is a number that isn't a mobile (a landline).
  UNTEXTABLE_ERROR_CODES = [21211, 21614]
  PKUT_NUMBER = '+18444355867'

  def perform(num, msg)
    unless Rails.env.production?
      puts "\e[31m DEV: Text Message to #{num}:\n#{msg} \e[0m"
      return
    end

    api = Twilio::REST::Client.new(ENV['PKUT_TWILIO_ACCOUNT_SID'], ENV['PKUT_TWILIO_AUTH_TOKEN'])
    msg.scan(/.{1,800}/m).each do |message|
      begin
        api.accounts.client.messages.create(
          body: message,
          to: num,
          from: PKUT_NUMBER
        )
      rescue Twilio::REST::RestError => e
        handle_failure(num, msg, e)
        return true if blacklisted?(e) || untextable?(e)
      end
    end
  end

  private

  def blacklisted?(error)
    error.code == BLACKLIST_ERROR_CODE || error.message.to_s.include?("blacklist")
  end

  def untextable?(error)
    UNTEXTABLE_ERROR_CODES.include?(error.code)
  end

  def handle_failure(num, msg, error)
    if blacklisted?(error)
      last_message_to(num, msg).try(:error!, "Blacklisted")
      users = stop_texting(num)
      alert_support("SMS blacklisted, but no user found: #{num}") if users.none?
    elsif untextable?(error)
      last_message_to(num, msg).try(:error!, error.message)
      users = stop_texting(num)
      accounts = users.map { |user| "##{user.id} #{user.email}" }.join(", ").presence || "no user found"
      alert_support("SMS failed: #{num}: #{error.message}\nTexting turned off for: #{accounts}")
    else
      last_message_to(num, msg).try(:error!, error.message)
      alert_support("SMS failed: #{num}: #{error.message}")
    end
  end

  # Every scheduled text checks can_receive_sms, so this stops them for good. Changing the
  # phone number on the account turns it back on.
  def stop_texting(num)
    return [] if strip_phone_number(num).blank?
    users = User.by_phone_number(num).to_a
    users.each { |user| user.update(can_receive_sms: false) }
    users
  end

  def alert_support(body)
    SlackNotifier.notify(body, "#server-errors")
  end

  def last_message_to(num, msg)
    stripped_number = strip_phone_number(num)
    return if stripped_number.blank?
    chat_room = ChatRoom.text.find_by(name: stripped_number)
    return if chat_room.nil?
    chat_room.messages.where(body: msg).order(:created_at).last
  end

end
