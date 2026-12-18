//! Cleans up what apps say about their text fields before Smithay sees it.
//!
//! Smithay 0.7 panics on values that the protocol does not define, so a single
//! broken or hostile app could end the session. Such values are replaced by
//! harmless ones here.

use smithay::{
    reexports::{
        wayland_protocols::wp::text_input::zv3::server::{
            zwp_text_input_manager_v3::ZwpTextInputManagerV3,
            zwp_text_input_v3::{ChangeCause, ContentHint, ContentPurpose, Request, ZwpTextInputV3},
        },
        wayland_server::{
            backend::ClientId, delegate_dispatch, delegate_global_dispatch, Client, DataInit, Dispatch, DisplayHandle,
            Resource, WEnum,
        },
    },
    wayland::text_input::{TextInputManagerState, TextInputUserData},
};

use crate::state::Larkspur;

/// No text cursor is further away or larger than this, in points. The limit
/// keeps sums of these numbers from overflowing.
const FAR: i32 = 1 << 20;

delegate_global_dispatch!(Larkspur: [ZwpTextInputManagerV3: ()] => TextInputManagerState);
delegate_dispatch!(Larkspur: [ZwpTextInputManagerV3: ()] => TextInputManagerState);

impl Dispatch<ZwpTextInputV3, TextInputUserData> for Larkspur {
    fn request(
        state: &mut Self, client: &Client, object: &ZwpTextInputV3, request: Request, data: &TextInputUserData,
        dh: &DisplayHandle, init: &mut DataInit<'_, Self>,
    ) {
        // The on-screen keyboard comes up while a place to type is in use.
        let id = object.id();
        match &request {
            Request::Enable => state.touch.typing_pending.push((id, true)),
            Request::Disable => state.touch.typing_pending.push((id, false)),
            Request::Commit => {
                let mut changes = std::mem::take(&mut state.touch.typing_pending);
                changes.retain(|(other, on)| if *other == id { state.typed_in(id.clone(), *on); false } else { true });
                state.touch.typing_pending = changes;
            }
            _ => {}
        }
        <TextInputManagerState as Dispatch<_, _, Self>>::request(state, client, object, clean(request), data, dh, init);
    }

    fn destroyed(state: &mut Self, client: ClientId, object: &ZwpTextInputV3, data: &TextInputUserData) {
        state.touch.typing_pending.retain(|(id, _)| *id != object.id());
        state.typed_in(object.id(), false);
        <TextInputManagerState as Dispatch<_, _, Self>>::destroyed(state, client, object, data);
    }
}

fn clean(request: Request) -> Request {
    match request {
        Request::SetTextChangeCause { cause: WEnum::Unknown(_) } => {
            Request::SetTextChangeCause { cause: WEnum::Value(ChangeCause::Other) }
        }
        Request::SetContentType { hint, purpose } => Request::SetContentType {
            // Keep the hints that are known; a newer app may send more.
            hint: WEnum::Value(match hint {
                WEnum::Value(hint) => hint,
                WEnum::Unknown(bits) => ContentHint::from_bits_truncate(bits),
            }),
            purpose: WEnum::Value(match purpose {
                WEnum::Value(purpose) => purpose,
                WEnum::Unknown(_) => ContentPurpose::Normal,
            }),
        },
        Request::SetSurroundingText { text, cursor, anchor } => {
            let within = |at: i32| at.clamp(0, text.len() as i32);
            let (cursor, anchor) = (within(cursor), within(anchor));
            Request::SetSurroundingText { text, cursor, anchor }
        }
        Request::SetCursorRectangle { x, y, width, height } => Request::SetCursorRectangle {
            x: x.clamp(-FAR, FAR),
            y: y.clamp(-FAR, FAR),
            width: width.clamp(0, FAR),
            height: height.clamp(0, FAR),
        },
        other => other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unknown_values_become_harmless() {
        let Request::SetContentType { hint, purpose } =
            clean(Request::SetContentType { hint: WEnum::Unknown(0x8000_0001), purpose: WEnum::Unknown(99) })
        else { panic!() };
        assert_eq!(hint, WEnum::Value(ContentHint::Completion));
        assert_eq!(purpose, WEnum::Value(ContentPurpose::Normal));
        let Request::SetTextChangeCause { cause } = clean(Request::SetTextChangeCause { cause: WEnum::Unknown(7) })
        else { panic!() };
        assert_eq!(cause, WEnum::Value(ChangeCause::Other));
    }

    #[test]
    fn numbers_stay_in_range() {
        let Request::SetCursorRectangle { x, y, width, height } =
            clean(Request::SetCursorRectangle { x: i32::MIN, y: 5, width: -10, height: i32::MAX })
        else { panic!() };
        assert_eq!((x, y, width, height), (-FAR, 5, 0, FAR));
        let Request::SetSurroundingText { cursor, anchor, .. } =
            clean(Request::SetSurroundingText { text: "text".into(), cursor: -5, anchor: 900 })
        else { panic!() };
        assert_eq!((cursor, anchor), (0, 4));
    }
}
