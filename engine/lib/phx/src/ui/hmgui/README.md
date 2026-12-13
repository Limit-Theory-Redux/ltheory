# HmGui

HmGui (Hybrid Mode GUI) is a Graphical User Interface (GUI) framework that combines the best parts of the Immediate Mode and Retained Mode GUI models while minimizing their downsides.

The basic element of HmGui is the **widget**. There are three fundamental types of widgets: Text, Rect (rectangle), and Container. All more complex HmGui elements, such as Label, Textbox, Button, Checkbox, and Menu, are composed of combinations of these three basic widget types.

A widget represents an object covering a rectangular area to which can be assigned several different types of layout (positioning), appearance settings.

These features of HmGui are sufficient to accurately build complex GUI structures.

## Layout System

The HmGui layout system is based on the following property assignments:

1. Layout model of the container: Stack, Horizontal, Vertical
2. Alignment of child elements.
   - horizontal: Center, Left (default), Right, Expand, Stretch
   - vertical: Center, Top (default), Right, Expand, Stretch
3. Size specification: Fixed, Percent
4. Decorations: padding, spacing, margin and border

All of these properties can affect how elements are placed on the screen relative to each other and to the parent.

### Layout Model

A Container is a widget that may or may not have child elements attached to it. If it does, those child elements will be drawn such that they are positioned inside their parent Container according to the layout model assigned to that Container.

HmGui supports three layout models for arranging child elements in a Container:

- **Stack** (elements are drawn on top of each other and may overlap)
- **Horizontal** (elements are drawn horizontally from left to right without overlapping)
- **Vertical** (elements are drawn vertically from top to bottom without overlapping)

In addition to a parent Container's layout model, the positioning of elements in a Container is also affected by several properties of child elements:

- **alignment** - telling an element to attach one or more of its four sides (Left, Right, Top and Bottom) to its parent's side, to be centered in its parent, to expand to the parent sides (docking), or to stretch to the parent sides or as far as possible (inside its parent) either vertically or horizontally
- **fixed/percent size** - telling an element to either:
  - span a fixed size in pixels, or
  - expand, if possible, to a percentage of its parent's size
- **padding** - transparent space in pixels between the Container's enclosing Rect and its children
- **spacing** - transparent space in pixels between each child in either a Horizontal or Vertical layout
- **border** - styled space in pixels outside a Container rect
- **margin** - transparent space in pixels outside a Container and its border if one is specified

All elements may have alignment and fixed/percent size property values assigned to them.

Containers may also have decoration property values assigned to them, which may affect how child elements are laid out inside them.

Example:
```lua
Gui:beginHorizontalContainer()
Gui:setFixedSize(100, 100)

Gui:rect()
Gui:setFixedHeight(10)
Gui:setFixedWidth(20)

Gui:rect()
Gui:setFixedHeight(10)
Gui:setFixedWidth(20)

Gui:rect()
Gui:setFixedHeight(10)
Gui:setFixedWidth(20)

Gui:endContainer()
```
All three Rect elements will be drawn in a horizontal row, in order from left to right next to each other, with the entire group of three Rects centered in their parent Container. Each element will retain its fixed height and width.

### Alignment

Alignment is a property that can be used to position an element in relation to any of the four sides of its parent Container, or to the element beside the selected child element in the designated direction.

There are two dimensions along which elements can be aligned: Horizontal (width) and Vertical (height). In both alignment dimensions, one of the following parameters can be specified: Center, Left (default), Right, Top (default), Bottom, Expand, and Stretch.

The HmGui programmer can set alignment for both dimensions independently.

Stretching an element in the horizontal or vertical dimension by alignment always has priority over fixed/percent size in that dimension. If both alignment and a fixed or percent size are specified for an element, the alignment effect will be applied.

Example:
```lua
Gui:beginStackContainer()
Gui:setFixedSize(100, 100)

Gui:rect()
Gui:setFixedWidth(20)
Gui:setVerticalAlignment(AlignVertical.Stretch)

Gui:rect()
Gui:setFixedHeight(20)
Gui:setHorizontalAlignment(AlignHorizontal.Stretch)

Gui:rect()
Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)

Gui:endContainer()
```
Because this Container has been told to use the Stack layout model (through the command `Gui:beginStackContainer()`, these three Rects will overlap. There will be one tall, skinny Rect on the left; one short, wide Rect at the top; and one Rect that fills the Container.

Additionally, the commands `setChildrenHorizontalAlignment()` and `setChildrenVerticalAlignment()` may be applied to Containers. These will impose one alignment effect on all of that Container's child elements. For example, to align all children to the left inside a container using the Vertical layout model, users can do the following:

```lua
Gui:beginVerticalContainer()
Gui:setFixedSize(100, 100)
Gui:setChildrenHorizontalAlignment(AlignHorizontal.Left)

Gui:rect()
Gui:setFixedWidth(20)

Gui:rect()
Gui:setFixedWidth(40)

Gui:rect()
Gui:setFixedWidth(30)

Gui:endContainer()
```

All of the three child Rect elements in this example will be drawn stacked on top of each other, in order from top to bottom, with each element's left side touching the left side of their parent container, and the group of three elements will be centered vertically by default (since no explicit Vertical alignment was specified).

#### Advanced Alignment

`Gui:setChildren*Alignment()` methods can be used for simple alignment of the Container's children. This alignment will be applied only for the children without explicit child alignment specification and explicit fixed/percent size (children alignment has lower priority than child fixed/percent size in contrast to child alignment that has higher priority).

Example:
```lua
Gui:beginHorizontalContainer()
Gui:setFixedSize(100, 100)
Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)

Gui:rect()

Gui:rect()
Gui:setFixedWidth(20)

Gui:rect()

Gui:endContainer()
```
In this example middle Rect will keep width of 20 pixels while first and last Rects will be stretched proportionally in the horizontal dimension to fill remaining parent's width.

### Fixed/Percent Size

Fixed size specifies a length in pixels.

It is possible for a child element to be defined to have a greater fixed size (height and/or width) than its parent Container. The part of the element outside its parent Container's extents will be clipped unless the Container has the scrollable property in that dimension set to true.

Percent size specifies length in terms of a percentage of the parent container's size.

In the case of a Container with a Horizontal or Vertical layout model specified, if a percent size is applied in the specified dimension, then that percentage will be calculated against the total parent size minus the size of all fixed sized elements and minus any padding in that dimension.

Example:
```lua
Gui:beginHorizontalContainer()
Gui:setFixedWidth(100)

Gui:rect()
Gui:setFixedWidth(20)

Gui:rect()
Gui:setPercentWidth(75)

Gui:rect()
Gui:setPercentWidth(25)

Gui:endContainer()
```
In this case the width of the second rect will be 60 and third one - 20 (instead of 75 and 25).

Any element size defined as a percent size may be reduced, possibly to 0, to prevent the total size of all elements in that dimension from exceeding their parent Container's size.

### Decorations

HmGui elements can be optionally assigned an outer margin (free space outside itself) and a border. These decorations are drawn outside of the element's enclosing rectangle. If the element is a Container, when fixed or percent sizes are specified for child elements, they are applied only to the current interior size of their parent Container.

Other decorations that Containers can have are inner padding (free space) inside its enclosing rectangle, and (for Containers with Horizontal or Vertical layout) spacing in between each child element in the dimension specified by that layout model.

Example:
```lua
Gui:beginHorizontalContainer()
Gui:setPadding(10)
Gui:setSpacing(5)

Gui:rect()
Gui:setFixedWidth(20)
Gui:setMargin(5, 5)

Gui:rect()
Gui:setPercentWidth(100)
Gui:setBorderWidth(2)

Gui:rect()
Gui:setFixedWidth(25)

Gui:endContainer()
```

## Rotating and tilting

Any widget can be drawn turned: `Gui:setRotation(degrees)` turns it clockwise,
and `Gui:setTilt(back, turn)` tilts it away in perspective, like a panel seen
at an angle (`back` tips its top away from you, `turn` takes its right side
away). Everything in the widget turns with it. It turns round its centre, or
the point `Gui:setTransformOrigin(x, y)` gives (design pixels from its top
left corner), and a tilt is seen from `Gui:setPerspective(distance)` design
pixels, 1100 by default. Like the other setters, they apply to the last widget.

```lua
Gui:beginStackContainer()
Gui:setFixedSize(240, 130)
Gui:text("Speed 167 m/s", font, color)
Gui:endContainer()
Gui:setRotation(15)
Gui:setTilt(30, 0)
```

Layout doesn't follow a turn: the widget keeps its place and size and moves
nothing else, as CSS `transform` does. The mouse does follow it
(`Gui:isMouseOver` finds a turned widget where it is drawn), but the positions
HmGui reports back (`containerPos`, the mouse position) stay upright. Inside a
turned widget nothing is clipped, since a clip rect is upright on screen;
texts and images are sampled smoothly and rects get smooth edges, so they
stay clean at any angle. Layers begun inside it (dropdown lists, tooltips)
are not turned. In Lua components, `UIComponent.Container` takes the same as
its `rotation`, `tilt` and `transformOrigin` state. The `HmGuiTransforms` test
app shows each case.

## Images

`Gui:image(tex)` draws a texture stretched over its widget. By default it is
drawn as it is, texel for texel. Two settings change the last image:

- `Gui:setImageColor(color)` multiplies its texels by a colour, so one white
  icon can be drawn in any colour, and the colour's alpha fades it.
- `Gui:setImageSmooth(true)` samples it bilinearly between mip levels, for an
  image drawn at another size than its texture. Drawn smaller, it only stays
  smooth when the texture has mip levels: create it with
  `Tex2D.Create(w, h, format, { mips = true })` and call `genMipmap()` after
  filling it (`Tex2D.Load` gives a single level).

```lua
Gui:image(icon) -- a white icon
Gui:setImageColor(Color(1, 0.27, 0.27, 0.9))
Gui:setImageSmooth(true)
Gui:setFixedSize(18, 18)
```

## Text editing

HmGui provides text view component that can be single or multiline, and editable or read-only.

Text view accepts text data object that contains all information about text, its styling, cursor position and selection.

Example:
```lua
Gui:textView(textData, true)

if Gui:hasFocus() and Gui:getTextViewChanges(textData) then
    print(textData.text())
end
```
