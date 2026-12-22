mod alignment;
mod container;
mod data;
mod focus_type;
mod gui;
mod image;
mod layer;
mod look;
mod shape;
mod text;
mod text_line;
mod widget;

pub use alignment::*;
pub use container::*;
use data::*;
pub use focus_type::*;
pub use gui::*;
use layer::*;
pub use look::*;
pub use shape::*;
pub use text::*;
pub use text_line::*;
pub use widget::*;

pub use self::image::*;

const IDENT: &str = "  ";

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use glam::Vec2;

    use super::*;
    use crate::input::Input;
    use crate::render::Renderer;

    static mut RESOURCES_INITIALIZED: bool = false;

    struct WidgetCheck(
        &'static str,             // Widget name
        (f32, f32),               // Widget position
        (f32, f32),               // Widget outer size
        (f32, f32),               // Widget inner size
        Option<Vec<WidgetCheck>>, // Container widget children. None for non-container widget
    );

    fn init_test() -> (HmGui, Input, Renderer) {
        #[allow(unsafe_code)] // TODO: remove
        unsafe {
            if !RESOURCES_INITIALIZED {
                let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../");

                std::env::set_current_dir(&path).unwrap_or_else(|err| {
                    panic!(
                        "Cannot set current directory to: {}. Error: {err}",
                        path.display()
                    )
                });

                RESOURCES_INITIALIZED = true;
            }
        }

        let mut r = Renderer::without_gpu();
        let hmgui = HmGui::new(&mut r, 1.0);
        (hmgui, Default::default(), r)
    }

    fn check_widget(gui: &HmGui, widget_id: WidgetId, expected: &WidgetCheck) {
        {
            let widget = gui.widget(widget_id);
            assert_eq!(
                (widget.pos, widget.size, widget.inner_size),
                (
                    Vec2::new(expected.1.0, expected.1.1),
                    Vec2::new(expected.2.0, expected.2.1),
                    Vec2::new(expected.3.0, expected.3.1)
                ),
                "[{}] - Wrong widget position, outer or inner sizes",
                expected.0
            );

            if expected.4.is_none() {
                assert!(
                    !matches!(widget.item, WidgetItem::Container(_)),
                    "[{}] - Expected non-container item",
                    expected.0
                );
                return;
            }
        }

        if let Some(expected_children) = &expected.4 {
            let children = gui.children_of(widget_id);
            assert_eq!(
                children.len(),
                expected_children.len(),
                "[{}] - Wrong number of children",
                expected.0
            );

            for (child_id, expected_child) in children.into_iter().zip(expected_children.iter()) {
                check_widget(gui, child_id, expected_child);
            }
        }
    }

    #[test]
    fn group_alpha_reaches_top_widgets_and_layers_once() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.set_group_alpha(0.5);
        gui.begin_stack_container();
        gui.rect();
        // a layer begun inside a dimmed panel: its root carries the panel's alpha
        gui.begin_layer();
        let inner_root = gui.root_of_current_layer();
        gui.rect();
        gui.end_layer();
        gui.end_container();
        // a layer begun at the top, in the group
        gui.begin_layer();
        let top_root = gui.root_of_current_layer();
        gui.end_layer();
        gui.set_group_alpha(1.0);
        gui.begin_stack_container();
        gui.end_container();
        gui.end_gui(&mut r, &input);

        let root_children = gui.children_of(gui.root());
        let dimmed_id = root_children[0];
        assert_eq!(gui.widget(dimmed_id).group_alpha, 0.5);
        // its child is not dimmed again
        let dimmed_children = gui.children_of(dimmed_id);
        assert_eq!(gui.widget(dimmed_children[0]).group_alpha, 1.0);
        assert_eq!(gui.widget(root_children[1]).group_alpha, 1.0);
        assert_eq!(gui.widget(inner_root).group_alpha, 0.5);
        assert_eq!(gui.widget(top_root).group_alpha, 0.5);
    }

    #[test]
    fn test_hmgui_stack_layout_basic() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Center, AlignVertical::Center);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (135.0, 85.0),
                    (30.0, 30.0),
                    (30.0, 30.0),
                    Some(vec![
                        WidgetCheck("Rect1", (135.0, 90.0), (30.0, 20.0), (30.0, 20.0), None),
                        WidgetCheck("Rect2", (140.0, 85.0), (20.0, 30.0), (20.0, 30.0), None),
                    ]),
                )]),
            ),
        );
    }

    #[test]
    fn test_hmgui_stack_layout_stretch() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (0.0, 0.0),
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one
                    Some(vec![
                        WidgetCheck("Rect1", (135.0, 90.0), (30.0, 20.0), (30.0, 20.0), None),
                        WidgetCheck("Rect2", (140.0, 85.0), (20.0, 30.0), (20.0, 30.0), None),
                    ]),
                )]),
            ),
        );
    }

    // Widget docking/stretch has priority over fixed size.
    #[test]
    fn test_hmgui_stack_layout_docking_fixed_size_priority() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_fixed_size(50.0, 50.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (0.0, 0.0),
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one. Ignoring fixed size
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (135.0, 90.0), (30.0, 20.0), (30.0, 20.0), None),
                        WidgetCheck("Rect2", (140.0, 85.0), (20.0, 30.0), (20.0, 30.0), None),
                    ]),
                )]),
            ),
        );
    }

    // Test horizontal and vertical stretching in combination with the fixed size
    #[test]
    fn test_hmgui_stack_layout_partial_stretch() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_width(30.0);
        gui.set_vertical_alignment(AlignVertical::Stretch);

        gui.rect();
        gui.set_fixed_height(30.0);
        gui.set_horizontal_alignment(AlignHorizontal::Stretch);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (0.0, 0.0),
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one. Ignoring fixed size
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (135.0, 0.0), (30.0, 200.0), (30.0, 200.0), None), // Stretched vertically
                        WidgetCheck("Rect2", (0.0, 85.0), (300.0, 30.0), (300.0, 30.0), None), // Stretched horizontally
                    ]),
                )]),
            ),
        );
    }

    // Sticking to the sides.
    #[test]
    fn test_hmgui_stack_layout_stick_to_sides() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);
        gui.set_horizontal_alignment(AlignHorizontal::Left);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.set_horizontal_alignment(AlignHorizontal::Right);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);
        gui.set_vertical_alignment(AlignVertical::Top);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.set_vertical_alignment(AlignVertical::Bottom);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (0.0, 0.0),
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (0.0, 90.0), (30.0, 20.0), (30.0, 20.0), None), // Stick to the left
                        WidgetCheck("Rect2", (280.0, 85.0), (20.0, 30.0), (20.0, 30.0), None), // Stick to the right
                        WidgetCheck("Rect3", (135.0, 0.0), (30.0, 20.0), (30.0, 20.0), None), // Stick to the top
                        WidgetCheck("Rect4", (140.0, 170.0), (20.0, 30.0), (20.0, 30.0), None), // Stick to the bottom
                    ]),
                )]),
            ),
        );
    }

    // Oversize parent widget/container.
    #[test]
    fn test_hmgui_stack_layout_oversize() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(500.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 400.0);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (0.0, 0.0),
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (-100.0, 90.0), (500.0, 20.0), (500.0, 20.0), None), // Vertical oversize
                        WidgetCheck("Rect2", (140.0, -100.0), (20.0, 400.0), (20.0, 400.0), None), // Horizontal oversize
                    ]),
                )]),
            ),
        );
    }

    // Vertical layout
    #[test]
    fn test_hmgui_vertical_layout_stretch() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_height(20.0);
        gui.set_horizontal_alignment(AlignHorizontal::Stretch);

        gui.rect();
        gui.set_fixed_width(20.0);
        gui.set_vertical_alignment(AlignVertical::Stretch);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Vertical",
                    (0.0, 0.0),
                    (300.0, 200.0), // Vertical container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (135.0, 0.0), (30.0, 20.0), (30.0, 20.0), None), // Fixed size
                        WidgetCheck("Rect2", (0.0, 20.0), (300.0, 20.0), (300.0, 20.0), None), // Fixed height, stretch horizontal
                        WidgetCheck("Rect3", (140.0, 40.0), (20.0, 65.0), (20.0, 65.0), None), // Fixed width, stretch vertical
                        WidgetCheck("Rect4", (140.0, 105.0), (20.0, 30.0), (20.0, 30.0), None), // Fixed size
                        WidgetCheck("Rect5", (0.0, 135.0), (300.0, 65.0), (300.0, 65.0), None), // Stretch all
                    ]),
                )]),
            ),
        );
    }

    #[test]
    fn test_hmgui_vertical_layout_stretch_secondary_dim() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Stretch, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Vertical",
                    (0.0, 0.0),
                    (300.0, 200.0), // Vertical container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (0.0, 0.0), (300.0, 20.0), (300.0, 20.0), None), // Fixed size
                        WidgetCheck("Rect2", (0.0, 20.0), (300.0, 30.0), (300.0, 30.0), None), // Fixed size
                        WidgetCheck("Rect3", (0.0, 50.0), (300.0, 150.0), (300.0, 150.0), None), // Stretch all
                    ]),
                )]),
            ),
        );
    }

    #[test]
    fn test_hmgui_vertical_layout_dock_children() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        // Vertical 1: dock top
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Top);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.end_container();

        // Vertical 2: dock bottom
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Bottom);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Vertical1",
                        (0.0, 0.0),
                        (300.0, 200.0), // Vertical container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (135.0, 0.0), (30.0, 20.0), (30.0, 20.0), None),
                            WidgetCheck("Rect2", (140.0, 20.0), (20.0, 30.0), (20.0, 30.0), None),
                        ]),
                    ),
                    WidgetCheck(
                        "Vertical2",
                        (0.0, 0.0),
                        (300.0, 200.0), // Vertical container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (135.0, 150.0), (30.0, 20.0), (30.0, 20.0), None),
                            WidgetCheck("Rect2", (140.0, 170.0), (20.0, 30.0), (20.0, 30.0), None),
                        ]),
                    ),
                ]),
            ),
        );
    }

    // Horizontal layout
    #[test]
    fn test_hmgui_horizontal_layout_stretch() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_vertical_alignment(AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_width(20.0);
        gui.set_vertical_alignment(AlignVertical::Stretch);

        gui.rect();
        gui.set_fixed_height(20.0);
        gui.set_horizontal_alignment(AlignHorizontal::Stretch);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Horizontal",
                    (0.0, 0.0),
                    (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (0.0, 90.0), (30.0, 20.0), (30.0, 20.0), None), // Fixed size
                        WidgetCheck("Rect2", (30.0, 0.0), (20.0, 200.0), (20.0, 200.0), None), // Fixed width, stretch vertical
                        WidgetCheck("Rect3", (50.0, 90.0), (115.0, 20.0), (115.0, 20.0), None), // Fixed height, stretch horizontal
                        WidgetCheck("Rect4", (165.0, 85.0), (20.0, 30.0), (20.0, 30.0), None), // Fixed size
                        WidgetCheck("Rect5", (185.0, 0.0), (115.0, 200.0), (115.0, 200.0), None), // Stretch all
                    ]),
                )]),
            ),
        );
    }

    #[test]
    fn test_hmgui_horizontal_layout_stretch_secondary_dim() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Stretch);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Horizontal",
                    (0.0, 0.0),
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (0.0, 0.0), (30.0, 200.0), (30.0, 200.0), None), // Fixed size
                        WidgetCheck("Rect2", (30.0, 0.0), (20.0, 200.0), (20.0, 200.0), None), // Fixed size
                        WidgetCheck("Rect3", (50.0, 0.0), (250.0, 200.0), (250.0, 200.0), None), // Stretch all
                    ]),
                )]),
            ),
        );
    }

    #[test]
    fn test_hmgui_horizontal_layout_dock_children() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        // Horizontal 1: dock left
        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Left, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.end_container();

        // Horizontal 2: dock right
        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Right, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Horizontal1",
                        (0.0, 0.0),
                        (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (0.0, 90.0), (30.0, 20.0), (30.0, 20.0), None),
                            WidgetCheck("Rect2", (30.0, 85.0), (20.0, 30.0), (20.0, 30.0), None),
                        ]),
                    ),
                    WidgetCheck(
                        "Horizontal2",
                        (0.0, 0.0),
                        (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (250.0, 90.0), (30.0, 20.0), (30.0, 20.0), None),
                            WidgetCheck("Rect2", (280.0, 85.0), (20.0, 30.0), (20.0, 30.0), None),
                        ]),
                    ),
                ]),
            ),
        );
    }

    #[test]
    fn test_hmgui_evenly_stretching() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        // Horizontal
        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Stretch, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_height(20.0);

        gui.rect();
        gui.set_fixed_height(30.0);

        gui.rect();
        gui.set_fixed_height(40.0);

        gui.end_container();

        // Vertical
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Stretch);

        gui.rect();
        gui.set_fixed_width(20.0);

        gui.rect();
        gui.set_fixed_width(30.0);

        gui.rect();
        gui.set_fixed_width(40.0);

        gui.rect();
        gui.set_fixed_width(50.0);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Horizontal",
                        (0.0, 0.0),
                        (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (0.0, 90.0), (100.0, 20.0), (100.0, 20.0), None),
                            WidgetCheck("Rect2", (100.0, 85.0), (100.0, 30.0), (100.0, 30.0), None),
                            WidgetCheck("Rect3", (200.0, 80.0), (100.0, 40.0), (100.0, 40.0), None),
                        ]),
                    ),
                    WidgetCheck(
                        "Vertical",
                        (0.0, 0.0),
                        (300.0, 200.0), // Vertical container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (140.0, 0.0), (20.0, 50.0), (20.0, 50.0), None),
                            WidgetCheck("Rect2", (135.0, 50.0), (30.0, 50.0), (30.0, 50.0), None),
                            WidgetCheck("Rect3", (130.0, 100.0), (40.0, 50.0), (40.0, 50.0), None),
                            WidgetCheck("Rect4", (125.0, 150.0), (50.0, 50.0), (50.0, 50.0), None),
                        ]),
                    ),
                ]),
            ),
        );
    }

    // Vertical: Margin, border, padding, spacing.
    #[test]
    fn test_hmgui_vertical_layout_margin_border_padding_spacing() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_vertical_container();
        gui.set_margin(5.0, 5.0);
        gui.set_border_width(5.0);
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_padding(20.0, 20.0);
        gui.set_spacing(10.0);
        gui.set_children_horizontal_alignment(AlignHorizontal::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.set_margin(13.0, 13.0);
        gui.set_border_width(2.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Vertical",
                    (0.0, 0.0),
                    (300.0, 200.0), // Vertical container expanded so has the same position and size as root one
                    (280.0, 180.0),
                    Some(vec![
                        WidgetCheck("Rect1", (135.0, 30.0), (30.0, 20.0), (30.0, 20.0), None), // Fixed size
                        WidgetCheck("Rect2", (125.0, 60.0), (50.0, 60.0), (20.0, 30.0), None), // Fixed size
                        WidgetCheck("Rect3", (30.0, 130.0), (240.0, 40.0), (240.0, 40.0), None), // Stretch all
                    ]),
                )]),
            ),
        );
    }

    // Horizontal: Margin, border, padding, spacing.
    #[test]
    fn test_hmgui_horizontal_layout_margin_border_padding_spacing() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_horizontal_container();
        gui.set_margin(5.0, 5.0);
        gui.set_border_width(5.0);
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_padding(20.0, 20.0);
        gui.set_spacing(10.0);
        gui.set_children_vertical_alignment(AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.set_margin(13.0, 13.0);
        gui.set_border_width(2.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Horizontal",
                    (0.0, 0.0),
                    (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                    (280.0, 180.0),
                    Some(vec![
                        WidgetCheck("Rect1", (30.0, 90.0), (30.0, 20.0), (30.0, 20.0), None), // Fixed size
                        WidgetCheck("Rect2", (70.0, 70.0), (50.0, 60.0), (20.0, 30.0), None), // Fixed size
                        WidgetCheck("Rect3", (130.0, 30.0), (140.0, 140.0), (140.0, 140.0), None), // Stretch all
                    ]),
                )]),
            ),
        );
    }

    // One-sided margins: the left/top margin moves the widget's inner rect,
    // the right/bottom margin only adds space after it.
    #[test]
    fn test_hmgui_one_sided_margins() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_children_horizontal_alignment(AlignHorizontal::Left);

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);
        gui.set_margin_ex(4.0, 6.0, 0.0, 0.0); // left and top only

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);
        gui.set_margin_ex(0.0, 0.0, 4.0, 6.0); // right and bottom only

        gui.rect();
        gui.set_fixed_size(30.0, 20.0);
        gui.set_margin_left(3.0);
        gui.set_margin_top(5.0);
        gui.set_margin_right(7.0);
        gui.set_margin_bottom(9.0);
        gui.set_border_width(2.0);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Vertical",
                    (0.0, 0.0),
                    (300.0, 200.0), // Vertical container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (0.0, 0.0), (34.0, 26.0), (30.0, 20.0), None),
                        WidgetCheck("Rect2", (0.0, 26.0), (34.0, 26.0), (30.0, 20.0), None),
                        WidgetCheck("Rect3", (0.0, 52.0), (44.0, 38.0), (30.0, 20.0), None),
                    ]),
                )]),
            ),
        );

        // check_widget compares outer positions; which side a margin is on shows in inner_pos.
        let vertical_id = gui.children_of(gui.root())[0];
        let inner_pos: Vec<Vec2> = gui
            .children_of(vertical_id)
            .into_iter()
            .map(|child_id| gui.widget(child_id).inner_pos)
            .collect();

        assert_eq!(
            inner_pos,
            vec![
                Vec2::new(4.0, 6.0),  // Moved by its left/top margin
                Vec2::new(0.0, 26.0), // A right/bottom margin doesn't move it
                Vec2::new(5.0, 59.0), // Left/top margin plus border
            ],
            "Inner rects must be offset by the left/top margin"
        );
    }

    #[test]
    fn test_hmgui_stack_percentage_size() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        // Stack
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        // Inside container

        gui.rect();
        gui.set_percent_width(70.0);
        gui.set_fixed_height(20.0);

        gui.rect();
        gui.set_fixed_width(30.0);
        gui.set_percent_height(60.0);

        // Outside container

        gui.rect();
        gui.set_percent_width(120.0);
        gui.set_fixed_height(20.0);

        gui.rect();
        gui.set_fixed_width(30.0);
        gui.set_percent_height(130.0);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (0.0, 0.0),
                    (300.0, 200.0), // Stack container expanded so has the same position and size as root one
                    (300.0, 200.0),
                    Some(vec![
                        WidgetCheck("Rect1", (45.0, 90.0), (210.0, 20.0), (210.0, 20.0), None),
                        WidgetCheck("Rect2", (135.0, 40.0), (30.0, 120.0), (30.0, 120.0), None),
                        WidgetCheck("Rect3", (-30.0, 90.0), (360.0, 20.0), (360.0, 20.0), None),
                        WidgetCheck("Rect4", (135.0, -30.0), (30.0, 260.0), (30.0, 260.0), None),
                    ]),
                )]),
            ),
        );
    }

    #[test]
    fn test_hmgui_horizontal_percentage_size() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        // Horizontal: first widget - fixed size - 20, second - 50% = 140, last - expands to non remaining width - 140
        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_percent_width(50.0);
        gui.set_min_width(0.0);
        gui.set_fixed_height(30.0);

        gui.rect();
        gui.set_fixed_height(40.0);
        gui.set_min_width(0.0);
        gui.set_horizontal_alignment(AlignHorizontal::Stretch);

        gui.end_container();

        // Horizontal: first widget - fixed size - 20, second - 150% = 420, last widget shrinks to 0 width
        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_percent_width(150.0);
        gui.set_min_width(0.0);
        gui.set_fixed_height(30.0);

        gui.rect();
        gui.set_fixed_height(40.0);
        gui.set_min_width(0.0);
        gui.set_horizontal_alignment(AlignHorizontal::Stretch);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Horizontal1",
                        (0.0, 0.0),
                        (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (0.0, 85.0), (20.0, 30.0), (20.0, 30.0), None),
                            WidgetCheck("Rect2", (20.0, 85.0), (150.0, 30.0), (150.0, 30.0), None),
                            WidgetCheck("Rect3", (170.0, 80.0), (130.0, 40.0), (130.0, 40.0), None),
                        ]),
                    ),
                    WidgetCheck(
                        "Horizontal2",
                        (0.0, 0.0),
                        (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect4", (-85.0, 85.0), (20.0, 30.0), (20.0, 30.0), None),
                            WidgetCheck("Rect5", (-65.0, 85.0), (450.0, 30.0), (450.0, 30.0), None),
                            WidgetCheck("Rect6", (385.0, 80.0), (0.0, 40.0), (0.0, 40.0), None),
                        ]),
                    ),
                ]),
            ),
        );
    }

    #[test]
    fn test_hmgui_vertical_percentage_size() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        // Vertical: first widget - fixed size - 30, second - 50% = 85, last - expands to non remaining width - 115
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_fixed_width(30.0);
        gui.set_min_height(0.0);
        gui.set_percent_height(50.0);

        gui.rect();
        gui.set_fixed_width(40.0);
        gui.set_min_height(0.0);
        gui.set_vertical_alignment(AlignVertical::Stretch);

        gui.end_container();

        // Vertical: first widget - fixed size - 30, second - 120% = 204, last widget shrinks to 0 width
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);

        gui.rect();
        gui.set_fixed_width(30.0);
        gui.set_min_height(0.0);
        gui.set_percent_height(120.0);

        gui.rect();
        gui.set_fixed_width(40.0);
        gui.set_min_height(0.0);
        gui.set_vertical_alignment(AlignVertical::Stretch);

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Horizontal1",
                        (0.0, 0.0),
                        (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (140.0, 0.0), (20.0, 30.0), (20.0, 30.0), None),
                            WidgetCheck("Rect2", (135.0, 30.0), (30.0, 100.0), (30.0, 100.0), None),
                            WidgetCheck("Rect3", (130.0, 130.0), (40.0, 70.0), (40.0, 70.0), None),
                        ]),
                    ),
                    WidgetCheck(
                        "Horizontal2",
                        (0.0, 0.0),
                        (300.0, 200.0), // Horizontal container expanded so has the same position and size as root one
                        (300.0, 200.0),
                        Some(vec![
                            WidgetCheck("Rect1", (140.0, -35.0), (20.0, 30.0), (20.0, 30.0), None),
                            WidgetCheck("Rect2", (135.0, -5.0), (30.0, 240.0), (30.0, 240.0), None),
                            WidgetCheck("Rect3", (130.0, 235.0), (40.0, 0.0), (40.0, 0.0), None),
                        ]),
                    ),
                ]),
            ),
        );
    }

    #[test]
    fn test_hmgui_alignment_combination() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_horizontal_container();
        gui.set_horizontal_alignment(AlignHorizontal::Stretch);
        gui.set_spacing(0.0);
        gui.set_children_vertical_alignment(AlignVertical::Stretch);

        gui.begin_vertical_container();
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);
        gui.set_percent_width(10.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.end_container();

        gui.begin_horizontal_container();
        gui.set_horizontal_alignment(AlignHorizontal::Stretch);
        gui.set_children_horizontal_alignment(AlignHorizontal::Center);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.set_vertical_alignment(AlignVertical::Center);
        gui.end_container();

        gui.begin_stack_container();
        gui.set_percent_width(10.0);

        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.set_alignment(AlignHorizontal::Center, AlignVertical::Center);
        gui.end_container();

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0), // Root widget should always keep it's position and size
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Horizontal",
                    (0.0, 0.0),
                    (300.0, 30.0), // Horizontal container expanded so has the same position and size as root one
                    (300.0, 30.0),
                    Some(vec![
                        WidgetCheck(
                            "Horizontal1",
                            (0.0, 0.0),
                            (30.0, 30.0),
                            (30.0, 30.0),
                            Some(vec![WidgetCheck(
                                "Rect1",
                                (5.0, 0.0),
                                (20.0, 30.0),
                                (20.0, 30.0),
                                None,
                            )]),
                        ),
                        WidgetCheck(
                            "Horizontal2",
                            (30.0, 0.0),
                            (240.0, 30.0),
                            (240.0, 30.0),
                            Some(vec![WidgetCheck(
                                "Rect2",
                                (140.0, 0.0),
                                (20.0, 30.0),
                                (20.0, 30.0),
                                None,
                            )]),
                        ),
                        WidgetCheck(
                            "Horizontal3",
                            (270.0, 0.0),
                            (30.0, 30.0),
                            (30.0, 30.0),
                            Some(vec![WidgetCheck(
                                "Rect3",
                                (275.0, 0.0),
                                (20.0, 30.0),
                                (20.0, 30.0),
                                None,
                            )]),
                        ),
                    ]),
                )]),
            ),
        );
    }

    #[test]
    fn test_hmgui_shape_widgets() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Center, AlignVertical::Center);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Center);

        // Shapes lay out like rects: they take the size the layout gives them.
        gui.annulus(&crate::render::Color::WHITE, 10.0, false);
        gui.set_fixed_size(120.0, 80.0);

        gui.wedge(&crate::render::Color::WHITE, 4.0, 270.0, 45.0, true);
        gui.set_fixed_size(60.0, 60.0);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Stack",
                    (90.0, 60.0),
                    (120.0, 80.0),
                    (120.0, 80.0),
                    Some(vec![
                        WidgetCheck("Annulus", (90.0, 60.0), (120.0, 80.0), (120.0, 80.0), None),
                        WidgetCheck("Wedge", (120.0, 70.0), (60.0, 60.0), (60.0, 60.0), None),
                    ]),
                )]),
            ),
        );

        // Each shape is centred in its widget, so both share the stack's
        // centre (150, 100), whatever their widget sizes.
        let stack_id = gui.children_of(gui.root())[0];
        // Both are drawn as strokes on a circle: (centre, radius, thickness).
        let looks = HmGuiLooks::new();
        let circles: Vec<_> = gui
            .children_of(stack_id)
            .into_iter()
            .map(|widget_id| {
                let widget = gui.widget(widget_id);
                let WidgetItem::Shape(shape) = &widget.item else {
                    panic!("Expected a shape widget");
                };
                match shape.geometry(widget.inner_pos, widget.inner_size, &looks) {
                    Some((
                        crate::render::Shape::Stroke,
                        crate::render::UIShapeGeometry::Stroke { stroke, .. },
                    )) => (
                        stroke.start + stroke.normal() / stroke.curvature,
                        1.0 / stroke.curvature.abs(),
                        stroke.thickness,
                    ),
                    other => panic!("Expected a stroke, got {other:?}"),
                }
            })
            .collect();

        let close = |a: Vec2, b: Vec2| a.distance(b) < 1e-3;
        // Radius 40 (half the widget's smaller side), 10 px thick: the
        // stroke runs along its middle, 35.
        assert!(close(circles[0].0, Vec2::new(150.0, 100.0)), "{circles:?}");
        assert!((circles[0].1 - 35.0).abs() < 1e-3, "{circles:?}");
        // Radius 30, 4 px deep.
        assert!(close(circles[1].0, Vec2::new(150.0, 100.0)), "{circles:?}");
        assert!((circles[1].1 - 28.0).abs() < 1e-3, "{circles:?}");
        assert_eq!(circles[1].2, 4.0);
    }

    // A fixed or percent size is kept when a child is bigger: the child
    // overflows (and is clipped), the container doesn't grow around it.
    #[test]
    fn test_hmgui_fixed_and_percent_size_containers_keep_their_size() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_fixed_size(100.0, 50.0);
        gui.rect();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_fixed_size(250.0, 20.0);
        gui.end_container();

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Right, AlignVertical::Top);
        gui.set_percent_size(20.0, 25.0); // 60 x 50
        gui.rect();
        gui.set_fixed_size(40.0, 80.0);
        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "FixedStack",
                        (0.0, 0.0),
                        (100.0, 50.0), // not 250 wide
                        (100.0, 50.0),
                        Some(vec![WidgetCheck(
                            "WideRect",
                            (0.0, 0.0),
                            (250.0, 20.0),
                            (250.0, 20.0),
                            None,
                        )]),
                    ),
                    WidgetCheck(
                        "PercentVertical",
                        (240.0, 0.0),
                        (60.0, 50.0), // not 80 high
                        (60.0, 50.0),
                        Some(vec![WidgetCheck(
                            "TallRect",
                            (240.0, 0.0),
                            (40.0, 80.0),
                            (40.0, 80.0),
                            None,
                        )]),
                    ),
                ]),
            ),
        );
    }

    // set_min_width/size work on containers: at least that big, bigger if
    // the content needs it.
    #[test]
    fn test_hmgui_min_size_on_containers() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_min_width(120.0);
        gui.rect();
        gui.set_fixed_size(40.0, 10.0);
        gui.end_container();

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Right, AlignVertical::Top);
        gui.set_min_size(30.0, 5.0);
        gui.rect();
        gui.set_fixed_size(80.0, 10.0);
        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "MinWidth",
                        (0.0, 0.0),
                        (120.0, 10.0), // wider than its content
                        (120.0, 10.0),
                        Some(vec![WidgetCheck(
                            "Rect",
                            (0.0, 0.0),
                            (40.0, 10.0),
                            (40.0, 10.0),
                            None,
                        )]),
                    ),
                    WidgetCheck(
                        "ContentWins",
                        (220.0, 0.0),
                        (80.0, 10.0), // the content is bigger than the min size
                        (80.0, 10.0),
                        Some(vec![WidgetCheck(
                            "Rect",
                            (220.0, 0.0),
                            (80.0, 10.0),
                            (80.0, 10.0),
                            None,
                        )]),
                    ),
                ]),
            ),
        );
    }

    // set_position: placed from the parent's top left inside its border
    // (padding doesn't apply), out of the layout.
    #[test]
    fn test_hmgui_positioned_widgets() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_padding(10.0, 10.0);
        gui.set_border_width(2.0);

        gui.rect();
        gui.set_fixed_size(50.0, 20.0);

        gui.rect();
        gui.set_fixed_size(30.0, 30.0);
        gui.set_position(100.0, 40.0);

        gui.rect();
        gui.set_fixed_size(50.0, 20.0);

        gui.end_container();

        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.rect();
        gui.set_percent_size(50.0, 10.0); // of the area it's placed in
        gui.set_position(150.0, 0.0);
        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Vertical",
                        (0.0, 0.0),
                        (74.0, 64.0), // sized by the two flowing rects only
                        (70.0, 60.0),
                        Some(vec![
                            WidgetCheck("Flow1", (12.0, 12.0), (50.0, 20.0), (50.0, 20.0), None),
                            WidgetCheck(
                                "Positioned",
                                (102.0, 42.0), // border (2) + position, no padding
                                (30.0, 30.0),
                                (30.0, 30.0),
                                None,
                            ),
                            WidgetCheck("Flow2", (12.0, 32.0), (50.0, 20.0), (50.0, 20.0), None), // right after Flow1
                        ]),
                    ),
                    WidgetCheck(
                        "Stack",
                        (0.0, 0.0),
                        (300.0, 200.0),
                        (300.0, 200.0),
                        Some(vec![WidgetCheck(
                            "PositionedPercent",
                            (150.0, 0.0),
                            (150.0, 20.0),
                            (150.0, 20.0),
                            None,
                        )]),
                    ),
                ]),
            ),
        );
    }

    // set_max_size caps a stretched and a fixed size.
    #[test]
    fn test_hmgui_max_size() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
        gui.set_max_size(100.0, 50.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_fixed_size(200.0, 80.0);
        gui.set_max_width(120.0);

        // a capped container doesn't grow around a wider child either
        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_max_width(80.0);
        gui.rect();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_fixed_size(200.0, 10.0);
        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck("Stretched", (0.0, 0.0), (100.0, 50.0), (100.0, 50.0), None),
                    WidgetCheck("Fixed", (0.0, 0.0), (120.0, 80.0), (120.0, 80.0), None),
                    WidgetCheck(
                        "CappedStack",
                        (0.0, 0.0),
                        (80.0, 10.0),
                        (80.0, 10.0),
                        Some(vec![WidgetCheck(
                            "Wide",
                            (0.0, 0.0),
                            (200.0, 10.0),
                            (200.0, 10.0),
                            None,
                        )]),
                    ),
                ]),
            ),
        );
    }

    // A layer below a widget starts under its border box: its margins don't count.
    #[test]
    fn test_hmgui_layer_below_starts_under_the_border_box() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_fixed_size(50.0, 30.0);
        gui.set_margin_ex(10.0, 20.0, 5.0, 7.0);
        gui.set_border_width(1.0);

        gui.begin_layer_below();
        gui.rect();
        gui.set_fixed_size(40.0, 10.0);
        gui.end_layer();

        gui.end_gui(&mut r, &input);

        // the rect's border box: (10, 20), 52 x 32
        let layer_root_id = gui.layer_root(1);
        assert_eq!(gui.widget(layer_root_id).pos, Vec2::new(10.0, 52.0));
    }

    // A container that sizes to its content makes room for its percent-sized
    // children's content: two rows of 50 % are as tall as twice the taller row,
    // so both rows fit (before, the column was 40 high and the second row cut).
    #[test]
    fn test_hmgui_percent_children_size_their_parent() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_spacing(0.0);

        gui.begin_stack_container();
        gui.set_percent_height(50.0);
        gui.rect();
        gui.set_fixed_size(40.0, 10.0);
        gui.end_container();

        gui.begin_stack_container();
        gui.set_percent_height(50.0);
        gui.rect();
        gui.set_fixed_size(20.0, 30.0);
        gui.end_container();

        gui.end_container();

        // Across the layout direction too: 25 % wide, 30 px of content -> 120.
        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Right, AlignVertical::Top);
        gui.begin_stack_container();
        gui.set_percent_width(25.0);
        gui.rect();
        gui.set_fixed_size(30.0, 10.0);
        gui.end_container();
        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Rows",
                        (0.0, 0.0),
                        (40.0, 60.0),
                        (40.0, 60.0),
                        Some(vec![
                            WidgetCheck(
                                "Row1",
                                (0.0, 0.0),
                                (40.0, 30.0),
                                (40.0, 30.0),
                                Some(vec![WidgetCheck(
                                    "Rect1",
                                    (0.0, 0.0),
                                    (40.0, 10.0),
                                    (40.0, 10.0),
                                    None,
                                )]),
                            ),
                            WidgetCheck(
                                "Row2",
                                (0.0, 30.0),
                                (20.0, 30.0),
                                (20.0, 30.0),
                                Some(vec![WidgetCheck(
                                    "Rect2",
                                    (0.0, 30.0),
                                    (20.0, 30.0),
                                    (20.0, 30.0),
                                    None,
                                )]),
                            ),
                        ]),
                    ),
                    WidgetCheck(
                        "Column",
                        (180.0, 0.0),
                        (120.0, 10.0),
                        (120.0, 10.0),
                        Some(vec![WidgetCheck(
                            "Quarter",
                            (180.0, 0.0),
                            (30.0, 10.0),
                            (30.0, 10.0),
                            Some(vec![WidgetCheck(
                                "Rect3",
                                (180.0, 0.0),
                                (30.0, 10.0),
                                (30.0, 10.0),
                                None,
                            )]),
                        )]),
                    ),
                ]),
            ),
        );
    }

    // A percent-sized rect has no content to make room for: a 1 % bar doesn't
    // make its parent bigger than it was (its default 20 px min size still
    // counts, as before).
    #[test]
    fn test_hmgui_percent_rect_does_not_grow_its_parent() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_spacing(0.0);
        gui.rect();
        gui.set_fixed_size(50.0, 10.0);
        gui.rect();
        gui.set_percent_width(1.0);
        gui.set_fixed_height(10.0);
        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Horizontal",
                    (0.0, 0.0),
                    (70.0, 10.0), // 50 + the bar's default 20, not 50 / 1 %
                    (70.0, 10.0),
                    Some(vec![
                        WidgetCheck("Fixed", (0.0, 0.0), (50.0, 10.0), (50.0, 10.0), None),
                        WidgetCheck("Bar", (50.0, 0.0), (0.7, 10.0), (0.7, 10.0), None),
                    ]),
                )]),
            ),
        );
    }

    // The space left along the layout direction comes from the children's
    // resolved sizes, so a percent-sized container (and one wider than its
    // content because of its min width) centres its children. Before, both
    // saw no space left and kept them at the start.
    #[test]
    fn test_hmgui_percent_and_min_size_containers_align_their_children() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_percent_width(50.0); // 150
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Top);
        gui.rect();
        gui.set_fixed_size(40.0, 10.0);
        gui.end_container();

        gui.begin_horizontal_container();
        gui.set_alignment(AlignHorizontal::Right, AlignVertical::Top);
        gui.set_min_width(100.0);
        gui.set_children_alignment(AlignHorizontal::Center, AlignVertical::Top);
        gui.rect();
        gui.set_fixed_size(40.0, 10.0);
        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![
                    WidgetCheck(
                        "Percent",
                        (0.0, 0.0),
                        (150.0, 10.0),
                        (150.0, 10.0),
                        Some(vec![WidgetCheck(
                            "Rect1",
                            (55.0, 0.0),
                            (40.0, 10.0),
                            (40.0, 10.0),
                            None,
                        )]),
                    ),
                    WidgetCheck(
                        "MinWidth",
                        (200.0, 0.0),
                        (100.0, 10.0),
                        (100.0, 10.0),
                        Some(vec![WidgetCheck(
                            "Rect2",
                            (230.0, 0.0),
                            (40.0, 10.0),
                            (40.0, 10.0),
                            None,
                        )]),
                    ),
                ]),
            ),
        );
    }

    // set_scale: what is set inside a scaled container is in design pixels.
    // Scales nest; sizes, padding, margins and borders all scale.
    #[test]
    fn test_hmgui_scale() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_scale(2.0);
        gui.set_padding(5.0, 5.0);

        gui.rect();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_fixed_size(30.0, 10.0);
        gui.set_margin(2.0, 2.0);
        gui.set_border_width(1.0);

        gui.begin_stack_container();
        gui.set_alignment(AlignHorizontal::Right, AlignVertical::Bottom);
        gui.set_scale(1.5); // 2 x 1.5 = 3
        assert_eq!(gui.container_scale(), 3.0); // known while building
        gui.rect();
        gui.set_fixed_size(10.0, 10.0);
        gui.end_container();

        gui.end_container();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Scaled",
                    (0.0, 0.0),
                    (92.0, 52.0), // padding 10 around a 72 x 32 rect
                    (92.0, 52.0),
                    Some(vec![
                        // 60 x 20, margins 4, border 2
                        WidgetCheck("Rect", (10.0, 10.0), (72.0, 32.0), (60.0, 20.0), None),
                        WidgetCheck(
                            "Nested",
                            (52.0, 12.0),
                            (30.0, 30.0),
                            (30.0, 30.0),
                            Some(vec![WidgetCheck(
                                "NestedRect",
                                (52.0, 12.0),
                                (30.0, 30.0),
                                (30.0, 30.0),
                                None,
                            )]),
                        ),
                    ]),
                )]),
            ),
        );
    }

    // Percentages need no scaling, a text gets its font at the scaled size,
    // and a layer begun in a scaled container is scaled like it.
    #[test]
    fn test_hmgui_scale_percent_text_and_layers() {
        let (mut gui, input, mut r) = init_test();
        let font = crate::render::Font::load(&mut r, "Unageo-Medium", 14);
        let font_x2 = crate::render::Font::load(&mut r, "Unageo-Medium", 28);
        let text_size = font_x2.get_size2(&mut r, "Scale").as_vec2();

        gui.begin_gui(300.0, 200.0);

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_scale(2.0);
        gui.set_fixed_width(100.0); // 200
        gui.set_spacing(0.0);

        gui.rect();
        gui.set_percent_width(50.0); // of 200
        gui.set_fixed_height(10.0); // 20

        gui.text("Scale", &font, &crate::render::Color::WHITE);

        gui.end_container();

        gui.begin_layer_below();
        gui.rect();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_fixed_size(10.0, 5.0); // 20 x 10
        gui.end_layer();

        gui.end_gui(&mut r, &input);

        check_widget(
            &gui,
            gui.root(),
            &WidgetCheck(
                "Root",
                (0.0, 0.0),
                (300.0, 200.0),
                (300.0, 200.0),
                Some(vec![WidgetCheck(
                    "Scaled",
                    (0.0, 0.0),
                    (200.0, 20.0 + text_size.y),
                    (200.0, 20.0 + text_size.y),
                    Some(vec![
                        WidgetCheck("Half", (0.0, 0.0), (100.0, 20.0), (100.0, 20.0), None),
                        WidgetCheck(
                            "Text",
                            (0.0, 20.0),
                            (text_size.x, text_size.y),
                            (text_size.x, text_size.y),
                            None,
                        ),
                    ]),
                )]),
            ),
        );

        let layer_root_id = gui.layer_root(1);
        let layer_rect_id = gui.children_of(layer_root_id)[0];
        assert_eq!(gui.widget(layer_rect_id).size, Vec2::new(20.0, 10.0));
    }

    // A scaled border lands on whole pixels and stays at least one wide.
    #[test]
    fn test_hmgui_scaled_borders() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);

        for scale in [0.4, 1.4, 2.6] {
            gui.rect();
            gui.set_scale(scale);
            gui.set_border_width(1.0);
        }

        gui.end_gui(&mut r, &input);

        let borders: Vec<f32> = gui
            .children_of(gui.root())
            .into_iter()
            .map(|widget_id| gui.widget(widget_id).border_width)
            .collect();
        assert_eq!(borders, vec![1.0, 1.0, 3.0]);
    }

    // A text breaks into lines at "\n", and with set_text_wrap where it is
    // wider than its max width: as wide as its widest line, as high as its
    // lines a line height apart.
    #[test]
    fn test_hmgui_text_lines() {
        let (mut gui, input, mut r) = init_test();
        let font = crate::render::Font::load(&mut r, "Unageo-Medium", 14);
        let color = crate::render::Color::WHITE;
        let width_of = |r: &mut Renderer, text: &str| font.get_size2(r, text).x as f32;
        let line_box = (font.ascent() + font.descent()) as f32;
        let between = font.get_line_height() as f32;

        let one = width_of(&mut r, "one");
        let three = width_of(&mut r, "three");
        let one_two = width_of(&mut r, "one two");

        gui.begin_gui(300.0, 200.0);

        gui.begin_vertical_container();
        gui.set_alignment(AlignHorizontal::Left, AlignVertical::Top);
        gui.set_spacing(0.0);

        gui.text("one\nthree", &font, &color);

        gui.text("one two three", &font, &color);
        gui.set_max_width(one_two + 1.0);
        gui.set_text_wrap(true);

        // without wrap a max width cuts it instead
        gui.text("one two three", &font, &color);
        gui.set_max_width(one_two + 1.0);

        gui.end_container();
        gui.end_gui(&mut r, &input);

        let column_id = gui.children_of(gui.root())[0];
        let sizes: Vec<Vec2> = gui
            .children_of(column_id)
            .into_iter()
            .map(|widget_id| gui.widget(widget_id).size)
            .collect();

        assert_eq!(sizes[0], Vec2::new(one.max(three), line_box + between));
        assert_eq!(sizes[1], Vec2::new(one_two.max(three), line_box + between));
        assert_eq!(sizes[2], Vec2::new(one_two + 1.0, line_box));
    }

    /// Each frame's widget arena is cleared when the next frame begins while
    /// retaining its backing Vec capacity so steady-state frames reuse storage.
    #[test]
    fn test_hmgui_frame_tree_is_freed() {
        let (mut gui, input, mut r) = init_test();

        gui.begin_gui(300.0, 200.0);
        gui.begin_stack_container();
        gui.begin_horizontal_container();
        gui.rect();
        gui.end_container();
        gui.end_container();
        gui.end_gui(&mut r, &input);

        let (len_before, cap_before) = gui.widget_arena_len_and_capacity();
        assert_eq!(len_before, 4); // root + stack + horizontal + rect

        gui.begin_gui(300.0, 200.0);
        let (len_after, cap_after) = gui.widget_arena_len_and_capacity();
        assert_eq!(len_after, 1, "last frame's widgets must be cleared");
        assert_eq!(
            cap_after, cap_before,
            "arena capacity must be retained across frames"
        );
    }

    /// Verify that steady-state `compute_size`, `layout`, and `scaled_font` cache hits
    /// perform zero heap allocations after warmup, over 100 frames of a scaled layout
    /// fixture with Stack, Horizontal, and Vertical containers.
    #[test]
    fn test_hmgui_steady_state_layout_and_scaled_font_zero_allocations() {
        use crate::test_alloc::count_allocs;

        let (mut gui, input, mut r) = init_test();
        let font = crate::render::Font::load(&mut r, "Unageo-Medium", 14);
        let color = crate::render::Color::WHITE;

        let build_scaled_fixture = |gui: &mut HmGui| {
            gui.begin_gui(1280.0, 960.0);
            gui.begin_vertical_container();
            gui.set_scale(1.5);
            gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
            gui.set_spacing(4.0);

            for _ in 0..20 {
                gui.begin_horizontal_container();
                gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Top);
                gui.set_spacing(6.0);

                gui.begin_stack_container();
                gui.set_fixed_size(200.0, 24.0);
                gui.rect();
                gui.text("Titanium Alloy", &font, &color);
                gui.end_container();

                gui.rect();
                gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Top);

                gui.text("1,420", &font, &color);
                gui.set_fixed_width(80.0);

                // Positioned child (out of flow)
                gui.rect();
                gui.set_position(4.0, 2.0);
                gui.set_fixed_size(8.0, 8.0);

                gui.end_container();
            }

            gui.end_container();
        };

        // Warmup frame: populates hmgui.data, scaled_fonts cache, and font shaping cache.
        // Other tests load fonts on other threads, which bumps the shared font generation
        // and drops every font's shaped lines; a frame is only counted if the generation
        // is still the one the caches were warmed at, from before it starts to after it ends.
        let mut warm_gen = font_generation();
        build_scaled_fixture(&mut gui);
        gui.end_gui(&mut r, &input);

        let frames = 100;
        let mut completed = 0usize;
        let mut compute_allocs = 0usize;
        let mut layout_allocs = 0usize;
        let mut scaled_font_allocs = 0usize;

        while completed < frames {
            build_scaled_fixture(&mut gui);
            gui.end_layer();
            let root = gui.root();

            let (frame_compute_allocs, frame_layout_allocs) = {
                gui.apply_scale(root, &mut r, 1.0);

                let (_, c_allocs) = count_allocs(|| {
                    gui.compute_size(root, &mut r);
                });
                let (_, l_allocs) = count_allocs(|| {
                    gui.layout(root, &mut r, &input);
                });
                (c_allocs, l_allocs)
            };

            let (_, sf_allocs) = count_allocs(|| {
                for _ in 0..40 {
                    let _ = gui.scaled_font(&mut r, &font, 1.5);
                }
            });

            if font_generation() != warm_gen {
                // A font registered elsewhere invalidated the shaping cache; re-warm.
                warm_gen = font_generation();
                build_scaled_fixture(&mut gui);
                gui.end_gui(&mut r, &input);
                continue;
            }

            compute_allocs += frame_compute_allocs;
            layout_allocs += frame_layout_allocs;
            scaled_font_allocs += sf_allocs;
            completed += 1;
        }

        assert_eq!(
            compute_allocs, 0,
            "steady-state HmGuiContainer::compute_size should perform 0 heap allocations"
        );
        assert_eq!(
            layout_allocs, 0,
            "steady-state HmGuiContainer::layout should perform 0 heap allocations"
        );
        assert_eq!(
            scaled_font_allocs, 0,
            "steady-state HmGui::scaled_font cache hits should perform 0 heap allocations"
        );
    }

    #[test]
    fn test_hmgui_unclipped_container_inlines_into_parent_layer() {
        let (mut gui, input, mut r) = init_test();
        let color = crate::render::Color::WHITE;

        gui.begin_gui(300.0, 200.0);
        // Unclipped container: should inline its children directly into the parent layer
        gui.begin_horizontal_container();
        gui.set_clipping(false);
        gui.rect();
        gui.set_fixed_size(20.0, 20.0);
        gui.set_background_color(&color);
        gui.rect();
        gui.set_fixed_size(20.0, 20.0);
        gui.set_background_color(&color);
        gui.end_container();

        // Clipped container: should push its own nested layer
        gui.begin_horizontal_container();
        gui.set_clipping(true);
        gui.rect();
        gui.set_fixed_size(20.0, 20.0);
        gui.set_background_color(&color);
        gui.end_container();
        gui.end_gui(&mut r, &input);

        gui.renderer.begin(&r);
        let root = gui.root();
        gui.draw_widget(root);
        gui.renderer.end();

        // Layers: 0 = UIRenderer root, 1 = HmGui root container (clip=true), 2 = clipped child container.
        // The unclipped container must NOT create an extra layer.
        assert_eq!(gui.renderer.layer_count(), 3);
    }

    /// Steady-state frames with unchanged widget counts must reuse arena
    /// capacity and perform zero per-widget or per-container heap allocations
    /// across `begin_gui`, widget construction, `end_gui`, and `draw`.
    #[test]
    fn test_hmgui_steady_state_arena_reuse_zero_widget_allocations() {
        use crate::test_alloc::count_allocs;

        let (mut gui, input, mut r) = init_test();
        let bg = crate::render::Color::new(0.1, 0.2, 0.3, 0.9);

        let build_frame = |gui: &mut HmGui| {
            gui.begin_gui(1280.0, 720.0);
            gui.begin_vertical_container();
            gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
            gui.set_spacing(4.0);
            for _ in 0..30 {
                gui.begin_horizontal_container();
                gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Top);
                gui.set_background_color(&bg);
                gui.begin_stack_container();
                gui.set_fixed_size(120.0, 24.0);
                gui.rect();
                gui.end_container();
                gui.rect();
                gui.set_fixed_size(60.0, 24.0);
                gui.end_container();
            }
            gui.end_container();

            gui.begin_layer_at_pos(Vec2::new(200.0, 100.0));
            gui.begin_stack_container();
            gui.set_fixed_size(150.0, 50.0);
            gui.rect();
            gui.end_container();
            gui.end_layer();
        };

        // Warmup frames grow arena, layers, data map, and UIRenderer buffers.
        for _ in 0..3 {
            build_frame(&mut gui);
            gui.end_gui(&mut r, &input);
            gui.renderer.begin(&r);
            for i in 0..2 {
                let root = gui.layer_root(i);
                gui.draw_widget(root);
            }
            gui.renderer.end();
        }

        let (expected_len, cap_before) = gui.widget_arena_len_and_capacity();

        let (_, total_allocs) = count_allocs(|| {
            for _ in 0..50 {
                build_frame(&mut gui);
                gui.end_gui(&mut r, &input);
                gui.renderer.begin(&r);
                for i in 0..2 {
                    let root = gui.layer_root(i);
                    gui.draw_widget(root);
                }
                gui.renderer.end();
            }
        });

        let (len_after, cap_after) = gui.widget_arena_len_and_capacity();
        assert_eq!(len_after, expected_len);
        assert_eq!(
            cap_after, cap_before,
            "steady-state frames must not grow widget arena capacity"
        );
        assert_eq!(
            total_allocs, 0,
            "steady-state frames with rects/containers/layers must perform 0 heap allocations"
        );
    }

    /// `HmGui::data` must prune stale container and `TextView` entries across
    /// screen transitions after the grace window, and clear `active_widget`
    /// when its hash is pruned.
    #[test]
    fn test_hmgui_data_pruning_across_screen_switches_and_active_widget_clear() {
        let (mut gui, input, mut r) = init_test();
        let mut td = TextData::new(
            "editable field",
            &TextStyle::default(),
            &crate::render::Color::WHITE,
            &crate::render::Color::WHITE,
            TextAlignment::Start,
            false,
        );

        // Screen A: many containers + a focused editable TextView.
        gui.begin_gui(800.0, 600.0);
        gui.begin_vertical_container();
        for _ in 0..10 {
            gui.begin_horizontal_container();
            gui.rect();
            gui.end_container();
        }
        gui.text_view(&mut td, true);
        gui.set_focus(true);
        gui.end_container();
        gui.end_gui(&mut r, &input);

        let screen_a_data_count = gui.data_len();
        // Root + vertical + 10 horizontals + 1 TextView = 13 entries.
        assert_eq!(screen_a_data_count, 13);
        assert!(gui.active_widget_hash().is_some());
        assert!(gui.has_active_input());

        // Switch to Screen B (minimal UI: only root + 1 stack container).
        // Within grace window (2 frames), stale entries are still retained.
        for _ in 0..2 {
            gui.begin_gui(800.0, 600.0);
            gui.begin_stack_container();
            gui.rect();
            gui.end_container();
            gui.end_gui(&mut r, &input);
            assert!(
                gui.data_len() >= screen_a_data_count,
                "entries should survive within grace window"
            );
        }

        // Frame after grace window expires: stale Screen A containers and TextView
        // must be pruned, and active_widget must be cleared.
        gui.begin_gui(800.0, 600.0);
        gui.begin_stack_container();
        gui.rect();
        gui.end_container();
        gui.end_gui(&mut r, &input);

        assert_eq!(
            gui.data_len(),
            2,
            "only active root + stack container should remain in HmGui::data"
        );
        assert_eq!(
            gui.active_widget_hash(),
            None,
            "active_widget must be cleared when its HmGuiData entry is pruned"
        );
        assert!(!gui.has_active_input());
    }

    #[test]
    #[ignore]
    fn bench_hmgui_multilayer_frame() {
        use std::time::Instant;

        use crate::test_alloc::count_allocs;

        let (mut gui, input, mut r) = init_test();
        let font = crate::render::Font::load(&mut r, "Unageo-Medium", 14);
        let color = crate::render::Color::WHITE;
        let bg = crate::render::Color::new(0.1, 0.12, 0.16, 0.9);

        let build_ui = |gui: &mut HmGui| {
            gui.begin_gui(1920.0, 1080.0);

            // Main HUD / overview panel
            gui.begin_vertical_container();
            gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Stretch);
            gui.set_spacing(4.0);
            gui.set_padding(8.0, 8.0);

            for i in 0..40 {
                gui.begin_horizontal_container();
                gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Top);
                gui.set_spacing(6.0);
                gui.set_background_color(&bg);

                gui.begin_stack_container();
                gui.set_fixed_size(120.0, 24.0);
                gui.rect();
                gui.text("Station Alpha Long Name That Overflows", &font, &color);
                gui.set_max_width(100.0);
                gui.end_container();

                gui.rect();
                gui.set_alignment(AlignHorizontal::Stretch, AlignVertical::Top);
                gui.set_fixed_height(24.0);

                gui.text("1,420 km", &font, &color);
                gui.set_fixed_width(72.0);

                if i == 5 {
                    gui.begin_layer_below();
                    gui.begin_vertical_container();
                    gui.set_fixed_size(180.0, 96.0);
                    gui.set_background_color(&bg);
                    for _ in 0..4 {
                        gui.rect();
                        gui.set_fixed_size(160.0, 20.0);
                    }
                    gui.end_container();
                    gui.end_layer();
                }

                gui.end_container();
            }

            gui.end_container();

            // Tooltip overlay layer
            gui.begin_layer_at_pos(Vec2::new(400.0, 300.0));
            gui.begin_stack_container();
            gui.set_fixed_size(200.0, 60.0);
            gui.set_background_color(&bg);
            gui.text("Target Telemetry Details", &font, &color);
            gui.end_container();
            gui.end_layer();
        };

        let draw_headless = |gui: &mut HmGui, r: &Renderer| {
            gui.renderer.begin(r);
            for layer_idx in 0..3 {
                let root = gui.layer_root(layer_idx);
                gui.draw_widget(root);
            }
            gui.renderer.end();
        };

        // Warmup
        for _ in 0..5 {
            build_ui(&mut gui);
            gui.end_gui(&mut r, &input);
            draw_headless(&mut gui, &r);
        }

        let frames = 200usize;
        let mut begin_ns = 0u128;
        let mut end_ns = 0u128;
        let mut draw_ns = 0u128;
        let mut total_allocs = 0usize;

        for _ in 0..frames {
            let ((b, e, d), allocs) = count_allocs(|| {
                let t0 = Instant::now();
                build_ui(&mut gui);
                let t1 = Instant::now();
                gui.end_gui(&mut r, &input);
                let t2 = Instant::now();
                draw_headless(&mut gui, &r);
                let t3 = Instant::now();
                (
                    (t1 - t0).as_nanos(),
                    (t2 - t1).as_nanos(),
                    (t3 - t2).as_nanos(),
                )
            });
            begin_ns += b;
            end_ns += e;
            draw_ns += d;
            total_allocs += allocs;
        }

        println!(
            "BENCHMARK_HMGUI: frames={frames} begin_us={:.2} end_us={:.2} draw_us={:.2} total_us={:.2} allocs_per_frame={:.2}",
            begin_ns as f64 / frames as f64 / 1000.0,
            end_ns as f64 / frames as f64 / 1000.0,
            draw_ns as f64 / frames as f64 / 1000.0,
            (begin_ns + end_ns + draw_ns) as f64 / frames as f64 / 1000.0,
            total_allocs as f64 / frames as f64,
        );
    }
}
