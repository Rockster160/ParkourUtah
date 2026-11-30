var last_message_timestamp = 0;
received_sound = new Audio('https://www.soundjay.com/button/sounds/button-47.mp3');

$(document).ready(function() {
  if ($('.messages-container').length > 0) {

    var params = parseParams();
    var user_id = $('.messages-container').attr('data-current-user-id');
    var room_id = $('.messages-container').attr('data-room-id');
    var channel_id = "room_" + room_id;
    var currently_typing = {};
    var unread_count = 0;
    var last_typing_sent_at = 0;

    App.messages = App.cable.subscriptions.create({
      channel: "MessageChannel",
      channel_id: channel_id
    }, {
      connected: function() {},
      disconnected: function() {},
      received: function(data) {
        if (data["is_typing"] != undefined) {
          userIsTyping(data)
        } else if (data["error"] != undefined) {
          messageErrored(data["error"])
        } else if (data["message"] != undefined) {
          receivedMessage(data["message"])
        } else {
          console.log("Unknown error: " + data);
        }
      },
      send_message: function(message) {
        return this.perform('send_message', {
          message: message,
          chat_room_id: room_id
        });
      },
      user_is_typing: function() {
        return this.perform('user_is_typing', {
          user_id: user_id,
          chat_room_id: room_id
        });
      }
    });

    $(window).focus(function() {
      markMessagesAsRead()
    })

    $('.messages-form .new-message-field').on('keydown keyup', function(evt) {
      var $form = $('.messages-form');
      if (evt.keyCode == KEY_EVENT_ENTER && !evt.shiftKey) {
        $form.submit();
      } else if (evt.keyCode != KEY_EVENT_BACKSPACE && evt.keyCode != KEY_EVENT_DELETE) {
        // Receivers keep the indicator up for 3s, so once a second keeps it steady.
        var now = Date.now();
        if (now - last_typing_sent_at >= 1000) {
          last_typing_sent_at = now;
          App.messages.user_is_typing();
        }
      }
    }).focus(function() {
      markMessagesAsRead()
    })

    markMessagesAsRead = function() {
      unread_count = 0;
      updatePageTitleWithUnreads();
      var read_ids = $('.chat-message.received').map(function() { return $(this).attr("data-read-id"); });
      if (read_ids.length > 0) {
        var url = $('.message-form').attr('data-messages-url') + '/mark_messages_as_read';
        $.post(url, {ids: read_ids.toArray()})
      }
    }

    userIsTyping = function(data) {
      var typing_user_id = data["typing_user_id"];
      if (typing_user_id != $('.messages-container').attr('data-current-user-id')) {
        currently_typing[typing_user_id] = currently_typing[typing_user_id] || {};
        currently_typing[typing_user_id].name = data["is_typing"];
        clearTimeout(currently_typing[typing_user_id].timeout);
        currently_typing[typing_user_id].timeout = setTimeout(function() {
          currently_typing[typing_user_id] = {};
          refreshTypingContainer();
        }, 3000)
        refreshTypingContainer();
      }
    }

    messageErrored = function(error) {
      $('.chat-message[data-read-id=' + error["message_id"] + '] > .message-body').append('<div class="text-error-message">Error: ' + error["message"] + '</div>')
      scrollBottomOfMessages();
      refreshTimeago();
    }

    receivedMessage = function(message_html) {
      var message = $(message_html);

      $('.messages-container').append(message);
      var current_user_id = $('.messages-container').attr('data-current-user-id') || 'none';
      $('.chat-message[data-sent-by-id=' + current_user_id + ']').removeClass('received').addClass('sent');
      scrollBottomOfMessages();
      refreshTimeago();
      last_message_timestamp = $('time.timeago').map(function() { return $(this).attr("datetime"); }).sort(function(a, b) { return a-b; }).last()[0];

      currently_typing[message.attr("data-sent-by-id")] = {};
      refreshTypingContainer();

      if (message.hasClass("received")) {
        received_sound.play();
        unread_count += 1;
        updatePageTitleWithUnreads()
      }

      if ($(window).is(':focus') || $('.new-message-field').is(':focus')) {
        markMessagesAsRead()
      }
    }

    updatePageTitleWithUnreads = function() {
      if (unread_count == 0) {
        document.title = "ParkourUtah"
      } else if (unread_count == 1) {
        document.title = "PKUT (1 unread message)"
      } else {
        document.title = "PKUT (" + unread_count + " unread messages)"
      }
    }

    $('.messages-form').submit(function(e) {
      e.preventDefault()

      var form = this, $form = $(this),
      $message_field = $form.find('.new-message-field'),
      message = $.trim($message_field.val()),
      form_data = $form.serialize();

      if (message.length == 0) {
        return false;
      }

      $message_field.val("");
      App.messages.send_message(message);

      return false;
    })

    typingNames = function(name_list) {
      if (name_list.length == 0) {
        return "";
      } else if (name_list.length == 1) {
        return name_list[0] + " is typing...";
      } else if (name_list.length == 2) {
        return name_list[0] + " and " + name_list[1] + " are typing...";
      } else if (name_list.length >= 3) {
        return name_list.reduce(function(prev, curr, i) {
          return prev + curr + ((i === name_list.length - 2) ? ', and ' : ', ')
        }, '').slice(0, -2);
      }
    }

    refreshTypingContainer = function() {
      var old_height = $('.typing-container').height();
      var names = [];
      for (user_key in currently_typing) {
        var user = currently_typing[user_key];
        if (user.name != undefined) {
          names.push(user.name);
        }
      }

      $('.typing-container').html(typingNames(names));
      var new_height = $('.typing-container').height();
      if (new_height > old_height) {
        $('.messages-container').animate({scrollTop: $('.messages-container')[0].scrollTop + (new_height - old_height)}, 300);
      }
    }

    scrollBottomOfMessages = function() {
      $('.important-alert-message').appendTo('.messages-container')
      $('.typing-container').appendTo('.messages-container')
      $('.messages-container').animate({scrollTop: $('.messages-container')[0].scrollHeight}, 300);
    }

    calculateHeightOfMessages = function() {
      var totalHeight = 0;
      $('.messages-container').children().each(function() {
        totalHeight += $(this).outerHeight(true);
      });
      return totalHeight;
    }

    queryNewMessages = function() {
      var params = parseParams();
      params["last_sync"] = parseInt(last_message_timestamp) + 1;
      var url = $('.message-form').attr('data-messages-url');
      $.get(url, params).success(function(data) {
        var previous_height = calculateHeightOfMessages();
        $('.messages-container').append(data);
        var new_height = calculateHeightOfMessages();
        var new_messages_received = new_height > previous_height;
        if (new_messages_received) {
          scrollBottomOfMessages();
          markMessagesAsRead();
        }
        refreshTimeago();
        last_message_timestamp = $('time.timeago').map(function() { return $(this).attr("datetime"); }).sort(function(a, b) { return a-b; }).last()[0];
      })
    }
    queryNewMessages();
  }
})
