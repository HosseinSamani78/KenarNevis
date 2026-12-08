use crate::models::{BlockSize, GridSlot};

pub const BENTO_COLUMN_COUNT: u32 = 2;

/// Input descriptor for packing an ordered sequence of NoteBlocks into a 2-column BentoGrid.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackItem {
    pub id: String,
    pub size: BlockSize,
    pub pinned: bool,
    pub order_index: u32,
}

/// Output placement from the 2-column BentoGrid skyline packer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackedItem {
    pub id: String,
    pub slot: GridSlot,
}

/// Pack `items` into a 2-column BentoGrid without overlaps.
///
/// Pinned items are placed ahead of unpinned items while preserving relative `order_index`
/// within each group. A 2-column skyline `[col0_height, col1_height]` places `1x1` items into
/// the shorter column (preferring column 0 on ties) and `2x1`/`2x2` items across both columns
/// at `max(col0_height, col1_height)`, guaranteeing monotonic top-to-bottom visual ordering.
pub fn pack_two_column_bento(mut items: Vec<PackItem>) -> (Vec<PackedItem>, u32) {
    items.sort_by(|a, b| {
        b.pinned
            .cmp(&a.pinned)
            .then_with(|| a.order_index.cmp(&b.order_index))
            .then_with(|| a.id.cmp(&b.id))
    });

    let mut skyline = [0u32, 0u32];
    let mut packed = Vec::with_capacity(items.len());

    for item in items {
        let col_span = item.size.col_span();
        let row_span = item.size.row_span();

        let slot = if col_span == 1 {
            let col = if skyline[0] <= skyline[1] { 0 } else { 1 };
            let row = skyline[col as usize];
            skyline[col as usize] = row + row_span;
            GridSlot::new(row, col, row_span, 1)
        } else {
            let row = skyline[0].max(skyline[1]);
            skyline[0] = row + row_span;
            skyline[1] = row + row_span;
            GridSlot::new(row, 0, row_span, BENTO_COLUMN_COUNT)
        };

        packed.push(PackedItem { id: item.id, slot });
    }

    let total_rows = skyline[0].max(skyline[1]);
    (packed, total_rows)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_two_compact_squares_pack_side_by_side() {
        let items = vec![
            PackItem {
                id: "a".into(),
                size: BlockSize::CompactSquare,
                pinned: false,
                order_index: 0,
            },
            PackItem {
                id: "b".into(),
                size: BlockSize::CompactSquare,
                pinned: false,
                order_index: 1,
            },
        ];

        let (packed, rows) = pack_two_column_bento(items);
        assert_eq!(rows, 1, "two 1x1 items should share a single row");
        assert_eq!(packed[0].slot, GridSlot::new(0, 0, 1, 1));
        assert_eq!(packed[1].slot, GridSlot::new(0, 1, 1, 1));
    }

    #[test]
    fn test_pinned_items_float_above_unpinned_and_never_overlap() {
        let items = vec![
            PackItem {
                id: "unpinned_wide".into(),
                size: BlockSize::WideCompact,
                pinned: false,
                order_index: 0,
            },
            PackItem {
                id: "pinned_tall".into(),
                size: BlockSize::WideTall,
                pinned: true,
                order_index: 2,
            },
            PackItem {
                id: "unpinned_sq1".into(),
                size: BlockSize::CompactSquare,
                pinned: false,
                order_index: 1,
            },
            PackItem {
                id: "unpinned_sq2".into(),
                size: BlockSize::CompactSquare,
                pinned: false,
                order_index: 3,
            },
        ];

        let (packed, rows) = pack_two_column_bento(items);
        assert_eq!(packed[0].id, "pinned_tall");
        assert_eq!(packed[0].slot, GridSlot::new(0, 0, 2, 2));
        assert_eq!(packed[1].slot, GridSlot::new(2, 0, 1, 2));
        assert_eq!(packed[2].slot, GridSlot::new(3, 0, 1, 1));
        assert_eq!(packed[3].slot, GridSlot::new(3, 1, 1, 1));
        assert_eq!(rows, 4);

        for i in 0..packed.len() {
            for j in (i + 1)..packed.len() {
                assert!(
                    !packed[i].slot.overlaps(&packed[j].slot),
                    "slots overlapped between {} and {}",
                    packed[i].id,
                    packed[j].id
                );
            }
        }
    }
}
