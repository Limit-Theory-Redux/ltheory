use super::Payload;

/// List of payloads of any types, in order: tables, arrays or a mix of values.
/// A list of one plain type is better sent as a typed array payload.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct PayloadArray {
    items: Vec<Payload>,
}

/// List of payloads of any types, in order.
#[luajit_ffi_gen::luajit_ffi]
impl PayloadArray {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns number of elements in the array.
    pub fn len(&self) -> usize {
        self.items.len()
    }

    /// Checks if array is empty.
    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    /// Returns payload at position 'index' (from 0).
    /// Returns `None`/`nil` if index is not less than the number of elements in the array.
    pub fn get(&self, index: usize) -> Option<&Payload> {
        self.items.get(index)
    }

    /// Add new element at the end of the array.
    pub fn add(&mut self, value: Payload) {
        self.items.push(value);
    }
}

impl PayloadArray {
    /// The elements, in order.
    pub fn iter(&self) -> impl Iterator<Item = &Payload> {
        self.items.iter()
    }
}

impl From<Vec<Payload>> for PayloadArray {
    fn from(items: Vec<Payload>) -> Self {
        Self { items }
    }
}
