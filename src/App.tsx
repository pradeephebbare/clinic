import { useEffect, useMemo, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import {
  AlertTriangle,
  BarChart3,
  Boxes,
  CalendarClock,
  ChevronRight,
  Download,
  LayoutDashboard,
  ListPlus,
  Menu,
  Minus,
  PackagePlus,
  Plus,
  Search,
  Settings,
  ShoppingCart,
  Sparkles,
  Truck,
  Trash2,
  X,
} from 'lucide-react';
import type {
  Batch,
  Category,
  Item,
  PurchaseOrder,
  StockMovement,
  Supplier,
} from '@/types/database';
import {
  batchStatusLabel,
  formatCurrency,
  formatDate,
  formatQuantity,
  getExpiryState,
  movementLabel,
  poStatusLabel,
} from '@/lib/format';
import { exportToCsv } from '@/lib/csv';
import { supabase } from '@/lib/supabase';

type Page = 'dashboard' | 'inventory' | 'batches' | 'expiry' | 'suppliers' | 'order-list' | 'orders' | 'reports' | 'settings';

type OrderListEntry = {
  itemId: string;
  quantity: number;
};

const navItems: Array<{ id: Page; label: string; icon: typeof LayoutDashboard }> = [
  { id: 'dashboard', label: 'Overview', icon: LayoutDashboard },
  { id: 'inventory', label: 'Inventory', icon: Boxes },
  { id: 'batches', label: 'Batches & receipts', icon: PackagePlus },
  { id: 'expiry', label: 'Expiry alerts', icon: CalendarClock },
  { id: 'suppliers', label: 'Suppliers', icon: Truck },
  { id: 'order-list', label: 'Order list', icon: ListPlus },
  { id: 'orders', label: 'Purchase orders', icon: ShoppingCart },
  { id: 'reports', label: 'Reports', icon: BarChart3 },
  { id: 'settings', label: 'Settings', icon: Settings },
];

function getItemName(items: Item[], id: string) {
  return items.find((item) => item.id === id)?.name ?? 'Unknown item';
}

function getItemSku(items: Item[], id: string) {
  return items.find((item) => item.id === id)?.sku ?? '—';
}

function getSupplierName(suppliers: Supplier[], id: string | null) {
  return suppliers.find((supplier) => supplier.id === id)?.name ?? 'Not assigned';
}

function PageHeader({
  eyebrow,
  title,
  description,
  action,
}: {
  eyebrow: string;
  title: string;
  description: string;
  action?: React.ReactNode;
}) {
  return (
    <div className="page-header">
      <div>
        <p className="eyebrow">{eyebrow}</p>
        <h1>{title}</h1>
        <p className="page-description">{description}</p>
      </div>
      {action}
    </div>
  );
}

function StatusBadge({ status }: { status: string }) {
  const tone = status === 'active' || status === 'received' ? 'success' : status === 'quarantined' || status === 'submitted' ? 'warning' : 'neutral';
  return <span className={`status-badge ${tone}`}>{status.replaceAll('_', ' ')}</span>;
}

function Modal({
  title,
  onClose,
  children,
}: {
  title: string;
  onClose: () => void;
  children: React.ReactNode;
}) {
  return (
    <div className="modal-backdrop" role="presentation" onMouseDown={onClose}>
      <section className="modal" role="dialog" aria-modal="true" aria-label={title} onMouseDown={(event) => event.stopPropagation()}>
        <header>
          <h2>{title}</h2>
          <button type="button" className="icon-button" onClick={onClose} aria-label="Close"><X size={20} /></button>
        </header>
        {children}
      </section>
    </div>
  );
}

function App({ session }: { session: Session }) {
  const [page, setPage] = useState<Page>('dashboard');
  const [menuOpen, setMenuOpen] = useState(false);
  const [items, setItems] = useState<Item[]>([]);
  const [batches, setBatches] = useState<Batch[]>([]);
  const [orders, setOrders] = useState<PurchaseOrder[]>([]);
  const [suppliers] = useState<Supplier[]>([]);
  const [categories] = useState<Category[]>([]);
  const [movements, setMovements] = useState<StockMovement[]>([]);
  const [search, setSearch] = useState('');
  const [modal, setModal] = useState<'item' | 'receive' | null>(null);
  const [toast, setToast] = useState('');
  const [clinicName, setClinicName] = useState('My Clinic');
  const userName = session.user.user_metadata.full_name || session.user.email?.split('@')[0] || 'Clinic user';
  const orderListStorageKey = `medstock-order-list:${session.user.id}`;
  const [orderList, setOrderList] = useState<OrderListEntry[]>(() => {
    try {
      const saved = localStorage.getItem(orderListStorageKey);
      if (!saved) return [];
      const parsed = JSON.parse(saved) as OrderListEntry[];
      return Array.isArray(parsed)
        ? parsed.filter((entry) => typeof entry.itemId === 'string' && Number(entry.quantity) > 0)
        : [];
    } catch (error) {
      console.error('Unable to read the saved order list.', error);
      return [];
    }
  });

  const showToast = (message: string) => {
    setToast(message);
    window.setTimeout(() => setToast(''), 2800);
  };

  useEffect(() => {
    try {
      localStorage.setItem(orderListStorageKey, JSON.stringify(orderList));
    } catch (error) {
      console.error('Unable to save the order list.', error);
    }
  }, [orderList, orderListStorageKey]);

  const itemStock = useMemo(() => items.map((item) => {
    const itemBatches = batches.filter((batch) => batch.item_id === item.id && batch.status !== 'depleted');
    const quantity = itemBatches.reduce((sum, batch) => sum + batch.current_quantity, 0);
    return { item, quantity, batches: itemBatches };
  }), [items, batches]);

  const expiring = useMemo(() => batches.filter((batch) => {
    const state = getExpiryState(batch.expiry_date, 30);
    return state === 'expired' || state === 'expiring_soon';
  }), [batches]);

  const lowStock = itemStock.filter(({ item, quantity }) => quantity <= item.reorder_threshold);
  const orderListItems = useMemo(
    () => orderList
      .map((entry) => ({
        ...entry,
        item: items.find((item) => item.id === entry.itemId),
      }))
      .filter((entry): entry is OrderListEntry & { item: Item } => Boolean(entry.item)),
    [items, orderList],
  );
  const activeValue = batches.reduce((sum, batch) => sum + batch.current_quantity * batch.unit_cost, 0);

  const navigate = (next: Page) => {
    setPage(next);
    setMenuOpen(false);
  };

  const addItem = (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const name = String(form.get('name') ?? '').trim();
    const sku = String(form.get('sku') ?? '').trim();
    if (!name || !sku) return;
    const newItem: Item = {
      id: `item-${Date.now()}`,
      clinic_id: 'current-clinic',
      category_id: String(form.get('category') || '') || null,
      preferred_supplier_id: String(form.get('supplier') || '') || null,
      sku,
      name,
      description: String(form.get('description') ?? ''),
      unit_of_measure: String(form.get('unit') ?? 'unit'),
      pack_size: String(form.get('pack_size') ?? '') || null,
      reorder_threshold: Number(form.get('threshold') ?? 0),
      storage_instructions: String(form.get('storage') ?? '') || null,
      requires_refrigeration: form.get('cold') === 'on',
      is_active: true,
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    };
    setItems((current) => [...current, newItem]);
    setModal(null);
    showToast(`${name} added to inventory`);
  };

  const receiveStock = (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const itemId = String(form.get('item') ?? '');
    const quantity = Number(form.get('quantity') ?? 0);
    if (!itemId || quantity <= 0) return;
    const batchNumber = String(form.get('batch') ?? '').trim();
    const newBatch: Batch = {
      id: `batch-${Date.now()}`,
      clinic_id: 'current-clinic',
      item_id: itemId,
      supplier_id: String(form.get('supplier') || '') || null,
      purchase_order_line_id: null,
      batch_number: batchNumber,
      expiry_date: String(form.get('expiry') || '') || null,
      received_date: String(form.get('received') || new Date().toISOString().slice(0, 10)),
      quantity_received: quantity,
      current_quantity: quantity,
      unit_cost: Number(form.get('cost') ?? 0),
      currency: 'USD',
      status: 'active',
      attachment_path: null,
      attachment_name: null,
      notes: String(form.get('notes') ?? '') || null,
      created_by: null,
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    };
    setBatches((current) => [...current, newBatch]);
    setMovements((current) => [
      ...current,
      {
        id: `movement-${Date.now()}`,
        clinic_id: 'current-clinic',
        item_id: itemId,
        batch_id: newBatch.id,
        purchase_order_id: null,
        supplier_id: newBatch.supplier_id,
        movement_type: 'receive',
        quantity_delta: quantity,
        quantity_before: 0,
        quantity_after: quantity,
        unit_cost: newBatch.unit_cost,
        currency: 'USD',
        reason: 'Stock received',
        reference: batchNumber,
        performed_by: null,
        performed_at: new Date().toISOString(),
        created_at: new Date().toISOString(),
      },
    ]);
    setModal(null);
    showToast(`${quantity} units of ${getItemName(items, itemId)} received`);
  };

  const exportInventory = () => {
    exportToCsv('medstock-inventory.csv', ['SKU', 'Item', 'Category', 'On hand', 'Unit', 'Reorder threshold', 'Status'], itemStock.map(({ item, quantity }) => [
      item.sku,
      item.name,
      categories.find((category) => category.id === item.category_id)?.name ?? '',
      quantity,
      item.unit_of_measure,
      item.reorder_threshold,
      quantity <= item.reorder_threshold ? 'Reorder' : 'Healthy',
    ]));
    showToast('Inventory report exported');
  };

  const receiveOrder = (id: string) => {
    setOrders((current) => current.map((order) => order.id === id ? { ...order, status: 'received' } : order));
    showToast('Purchase order marked as received');
  };

  const addToOrderList = (itemId: string) => {
    if (orderList.some((entry) => entry.itemId === itemId)) {
      showToast('This item is already on your order list');
      return;
    }
    setOrderList((current) => [...current, { itemId, quantity: 1 }]);
    showToast('Item added to order list');
  };

  const updateOrderQuantity = (itemId: string, quantity: number) => {
    if (quantity < 1) return;
    setOrderList((current) =>
      current.map((entry) => entry.itemId === itemId ? { ...entry, quantity } : entry),
    );
  };

  const removeFromOrderList = (itemId: string) => {
    setOrderList((current) => current.filter((entry) => entry.itemId !== itemId));
    showToast('Item removed from order list');
  };

  const filteredItems = itemStock.filter(({ item }) => `${item.name} ${item.sku}`.toLowerCase().includes(search.toLowerCase()));

  const renderDashboard = () => (
    <>
      <PageHeader eyebrow="Clinic command center" title={`Good morning, ${clinicName}`} description="Here is what needs attention across your clinic inventory." />
      <div className="metric-grid">
        <article className="metric-card teal"><span><Boxes size={22} /></span><div><p>Active inventory</p><strong>{items.length}</strong><small>{formatQuantity(batches.reduce((sum, batch) => sum + batch.current_quantity, 0))} units on hand</small></div></article>
        <article className="metric-card amber"><span><AlertTriangle size={22} /></span><div><p>Low stock</p><strong>{lowStock.length}</strong><small>Items below reorder point</small></div></article>
        <article className="metric-card rose"><span><CalendarClock size={22} /></span><div><p>Expiry attention</p><strong>{expiring.length}</strong><small>Expired or expiring in 30 days</small></div></article>
        <article className="metric-card violet"><span><ShoppingCart size={22} /></span><div><p>Open orders</p><strong>{orders.filter((order) => order.status !== 'received').length}</strong><small>Awaiting delivery</small></div></article>
      </div>
      <div className="dashboard-grid">
        <section className="panel">
          <div className="panel-heading"><div><p className="eyebrow">Stock health</p><h2>Low stock items</h2></div><button className="text-button" onClick={() => navigate('inventory')}>View inventory <ChevronRight size={16} /></button></div>
          <div className="list-stack">
            {lowStock.slice(0, 5).map(({ item, quantity }) => (
              <div className="list-row" key={item.id}><div className={`item-icon ${item.requires_refrigeration ? 'cold' : ''}`}>{item.requires_refrigeration ? '❄' : item.name.charAt(0)}</div><div className="row-main"><strong>{item.name}</strong><span>{item.sku} · {item.unit_of_measure}</span></div><div className="row-value"><strong>{quantity}</strong><span>of {item.reorder_threshold} min.</span></div></div>
            ))}
          </div>
        </section>
        <section className="panel">
          <div className="panel-heading"><div><p className="eyebrow">Risk watch</p><h2>Expiry alerts</h2></div><button className="text-button" onClick={() => navigate('expiry')}>View alerts <ChevronRight size={16} /></button></div>
          <div className="list-stack">
            {expiring.slice(0, 5).map((batch) => {
              const state = getExpiryState(batch.expiry_date, 30);
              return <div className="list-row" key={batch.id}><div className={`item-icon ${state === 'expired' ? 'danger' : 'warning'}`}><CalendarClock size={18} /></div><div className="row-main"><strong>{getItemName(items, batch.item_id)}</strong><span>Batch {batch.batch_number}</span></div><div className={`expiry-chip ${state}`}>{state === 'expired' ? 'Expired' : formatDate(batch.expiry_date)}</div></div>;
            })}
          </div>
        </section>
      </div>
      <section className="panel">
        <div className="panel-heading"><div><p className="eyebrow">Latest activity</p><h2>Recent stock movements</h2></div><button className="text-button" onClick={() => navigate('batches')}>All movements <ChevronRight size={16} /></button></div>
        <div className="table-wrap"><table><thead><tr><th>Item</th><th>Movement</th><th>Quantity</th><th>Reason</th><th>Date</th></tr></thead><tbody>{movements.map((movement) => <tr key={movement.id}><td><strong>{getItemName(items, movement.item_id)}</strong><span className="table-sub">{getItemSku(items, movement.item_id)}</span></td><td>{movementLabel(movement.movement_type)}</td><td className={movement.quantity_delta < 0 ? 'negative' : 'positive'}>{movement.quantity_delta > 0 ? '+' : ''}{movement.quantity_delta}</td><td>{movement.reason}</td><td>{formatDate(movement.performed_at)}</td></tr>)}</tbody></table></div>
      </section>
    </>
  );

  const renderInventory = () => (
    <>
      <PageHeader eyebrow="Catalog" title="Inventory" description="Manage items, reorder points, storage conditions, and on-hand quantities." action={<button className="primary-button" onClick={() => setModal('item')}><Plus size={18} /> Add item</button>} />
      <div className="toolbar"><label className="search-box"><Search size={18} /><input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search item or SKU…" /></label><button className="secondary-button" onClick={exportInventory}><Download size={17} /> Export CSV</button></div>
      <section className="panel table-panel"><div className="table-wrap"><table><thead><tr><th>Item</th><th>Category</th><th>On hand</th><th>Reorder point</th><th>Storage</th><th>Status</th><th>Action</th></tr></thead><tbody>{filteredItems.map(({ item, quantity }) => <tr key={item.id}><td><strong>{item.name}</strong><span className="table-sub">{item.sku} · {item.pack_size ?? item.unit_of_measure}</span></td><td>{categories.find((category) => category.id === item.category_id)?.name ?? 'Uncategorized'}</td><td><strong>{formatQuantity(quantity, item.unit_of_measure)}</strong></td><td>{item.reorder_threshold}</td><td>{item.requires_refrigeration ? '2–8°C cold chain' : 'Room temperature'}</td><td><StatusBadge status={quantity <= item.reorder_threshold ? 'reorder' : 'healthy'} /></td><td>{quantity === 1 ? <button className="text-button" onClick={() => addToOrderList(item.id)}><ListPlus size={16} /> Add to order list</button> : <span className="table-muted">—</span>}</td></tr>)}</tbody></table></div></section>
    </>
  );

  const renderBatches = () => (
    <>
      <PageHeader eyebrow="Stock control" title="Batches & receipts" description="Track lot numbers, quantities, expiry dates, and receiving history." action={<button className="primary-button" onClick={() => setModal('receive')}><PackagePlus size={18} /> Receive stock</button>} />
      <div className="toolbar"><label className="search-box"><Search size={18} /><input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search batch or item…" /></label></div>
      <section className="panel table-panel"><div className="table-wrap"><table><thead><tr><th>Item / batch</th><th>Supplier</th><th>Received</th><th>Expiry</th><th>On hand</th><th>Status</th></tr></thead><tbody>{batches.filter((batch) => `${getItemName(items, batch.item_id)} ${batch.batch_number}`.toLowerCase().includes(search.toLowerCase())).map((batch) => <tr key={batch.id}><td><strong>{getItemName(items, batch.item_id)}</strong><span className="table-sub">Batch {batch.batch_number}</span></td><td>{getSupplierName(suppliers, batch.supplier_id)}</td><td>{formatDate(batch.received_date)}</td><td>{formatDate(batch.expiry_date)}</td><td><strong>{formatQuantity(batch.current_quantity)}</strong></td><td><StatusBadge status={batchStatusLabel(batch.status)} /></td></tr>)}</tbody></table></div></section>
    </>
  );

  const renderExpiry = () => (
    <>
      <PageHeader eyebrow="Risk management" title="Expiry alerts" description="Prioritize expired and near-expiry batches before they reach clinical use." />
      <div className="alert-banner"><AlertTriangle size={22} /><div><strong>{expiring.length} batches need attention</strong><span>Review FEFO order, quarantine, or dispose of expired stock.</span></div></div>
      <section className="panel table-panel"><div className="table-wrap"><table><thead><tr><th>Item</th><th>Batch</th><th>Expiry date</th><th>Remaining</th><th>Risk</th><th>Action</th></tr></thead><tbody>{expiring.map((batch) => { const state = getExpiryState(batch.expiry_date, 30); return <tr key={batch.id}><td><strong>{getItemName(items, batch.item_id)}</strong><span className="table-sub">{getItemSku(items, batch.item_id)}</span></td><td>{batch.batch_number}</td><td>{formatDate(batch.expiry_date)}</td><td>{formatQuantity(batch.current_quantity)}</td><td><span className={`expiry-chip ${state}`}>{state === 'expired' ? 'Expired' : 'Expiring soon'}</span></td><td><button className="text-button" onClick={() => showToast(`Review task created for batch ${batch.batch_number}`)}>Create review</button></td></tr>; })}</tbody></table></div></section>
    </>
  );

  const renderSuppliers = () => (
    <>
      <PageHeader eyebrow="Supply network" title="Suppliers" description="Keep vendor contacts, payment terms, and purchasing details in one place." action={<button className="primary-button" onClick={() => showToast('Supplier form opened')}><Plus size={18} /> Add supplier</button>} />
      <div className="supplier-grid">{suppliers.map((supplier) => <article className="supplier-card" key={supplier.id}><div className="supplier-logo">{supplier.name.charAt(0)}</div><div className="supplier-title"><h2>{supplier.name}</h2><span>{supplier.default_currency} · Net {supplier.payment_terms_days} days</span></div><div className="supplier-info"><p><strong>Contact</strong>{supplier.contact_person}</p><p><strong>Email</strong>{supplier.email}</p><p><strong>Phone</strong>{supplier.phone}</p></div><button className="secondary-button full" onClick={() => showToast(`${supplier.name} details opened`)}>View supplier</button></article>)}</div>
    </>
  );

  const renderOrderList = () => (
    <>
      <PageHeader
        eyebrow="Reordering"
        title="Order list"
        description="Items with only one piece left, ready for your next supplier order."
        action={orderListItems.length > 0 ? <button className="secondary-button" onClick={() => setOrderList([])}><Trash2 size={17} /> Clear list</button> : undefined}
      />
      {orderListItems.length === 0 ? (
        <section className="empty-state">
          <div><ListPlus size={28} /></div>
          <h2>Your order list is empty</h2>
          <p>When an inventory item has one piece left, use “Add to order list” from the inventory page.</p>
          <button className="primary-button" onClick={() => navigate('inventory')}>View inventory</button>
        </section>
      ) : (
        <section className="panel order-list-panel">
          <div className="order-list-heading"><span>Item</span><span>On hand</span><span>Order quantity</span><span>Action</span></div>
          {orderListItems.map(({ item, quantity }) => (
              <div className="order-list-row" key={item.id}>
                <div><strong>{item.name}</strong><span>{item.sku} · {item.unit_of_measure}</span></div>
                <div><span className="last-piece">1 piece left</span></div>
                <div className="quantity-stepper">
                  <button type="button" onClick={() => updateOrderQuantity(item.id, quantity - 1)} aria-label={`Decrease ${item.name} order quantity`}><Minus size={15} /></button>
                  <input type="number" min="1" value={quantity} onChange={(event) => updateOrderQuantity(item.id, Number(event.target.value))} aria-label={`${item.name} order quantity`} />
                  <button type="button" onClick={() => updateOrderQuantity(item.id, quantity + 1)} aria-label={`Increase ${item.name} order quantity`}><Plus size={15} /></button>
                </div>
                <button className="icon-button danger" onClick={() => removeFromOrderList(item.id)} aria-label={`Remove ${item.name} from order list`}><Trash2 size={17} /></button>
              </div>
          ))}
          <div className="order-list-footer">
            <span>{orderListItems.length} {orderListItems.length === 1 ? 'item' : 'items'} ready to order</span>
            <button className="primary-button" onClick={() => showToast('Order list prepared for supplier review')}><ShoppingCart size={17} /> Prepare order</button>
          </div>
        </section>
      )}
    </>
  );

  const renderOrders = () => (
    <>
      <PageHeader eyebrow="Procurement" title="Purchase orders" description="Track submitted orders, deliveries, and partially received purchase lines." action={<button className="primary-button" onClick={() => showToast('New purchase order draft created')}><Plus size={18} /> New order</button>} />
      <div className="order-stack">{orders.map((order) => <article className="order-card" key={order.id}><div className="order-top"><div><p className="eyebrow">{order.po_number}</p><h2>{getSupplierName(suppliers, order.supplier_id)}</h2><span>Ordered {formatDate(order.order_date)} · Expected {formatDate(order.expected_delivery_date)}</span></div><StatusBadge status={poStatusLabel(order.status)} /></div><div className="order-lines">{order.lines?.map((line) => <div key={line.id}><span>{line.item?.name}</span><strong>{line.received_quantity} / {line.ordered_quantity} {line.item?.unit_of_measure}</strong></div>)}</div><div className="order-footer"><span>{formatCurrency((order.lines?.reduce((sum, line) => sum + line.ordered_quantity * line.expected_unit_cost, 0) ?? 0), order.currency)} total</span>{order.status !== 'received' && <button className="secondary-button" onClick={() => receiveOrder(order.id)}>Mark received</button>}</div></article>)}</div>
    </>
  );

  const renderReports = () => (
    <>
      <PageHeader eyebrow="Analytics" title="Reports" description="Turn inventory data into clear operational and financial summaries." />
      <div className="report-grid">
        <article className="report-card"><div className="report-icon"><Boxes size={22} /></div><h2>Inventory valuation</h2><p>Current stock value across active batches.</p><strong>{formatCurrency(activeValue)}</strong><button className="text-button" onClick={exportInventory}><Download size={16} /> Export inventory</button></article>
        <article className="report-card"><div className="report-icon amber"><AlertTriangle size={22} /></div><h2>Reorder report</h2><p>Items at or below configured reorder thresholds.</p><strong>{lowStock.length} items</strong><button className="text-button" onClick={() => navigate('inventory')}><ChevronRight size={16} /> Review items</button></article>
        <article className="report-card"><div className="report-icon rose"><CalendarClock size={22} /></div><h2>Expiry report</h2><p>Expired and near-expiry batch exposure.</p><strong>{expiring.length} batches</strong><button className="text-button" onClick={() => navigate('expiry')}><ChevronRight size={16} /> Review alerts</button></article>
      </div>
      <section className="panel"><div className="panel-heading"><div><p className="eyebrow">Stock distribution</p><h2>Inventory by category</h2></div></div><div className="bar-chart">{categories.map((category) => { const count = items.filter((item) => item.category_id === category.id).length; return <div className="bar-row" key={category.id}><span>{category.name}</span><div><i style={{ width: `${Math.max(8, count * 20)}%` }} /></div><strong>{count}</strong></div>; })}</div></section>
    </>
  );

  const renderSettings = () => (
    <>
      <PageHeader eyebrow="Workspace" title="Clinic settings" description="Configure clinic identity, inventory policy, and alert preferences." />
      <section className="panel settings-panel"><form onSubmit={(event) => { event.preventDefault(); const form = new FormData(event.currentTarget); setClinicName(String(form.get('clinic_name') ?? clinicName)); showToast('Clinic settings saved'); }}><div className="form-section"><h2>Clinic profile</h2><div className="form-grid"><label><span>Clinic name</span><input name="clinic_name" defaultValue={clinicName} /></label><label><span>Clinic code</span><input defaultValue="CLINIC-01" /></label><label><span>Timezone</span><select defaultValue="America/New_York"><option>America/New_York</option><option>UTC</option><option>Asia/Kolkata</option></select></label><label><span>Default currency</span><select defaultValue="USD"><option>USD</option><option>EUR</option><option>GBP</option><option>INR</option></select></label></div></div><div className="form-section"><h2>Inventory policy</h2><div className="form-grid"><label><span>Expiry warning period</span><div className="input-suffix"><input type="number" defaultValue="30" /><b>days</b></div></label><label className="toggle-row"><span><strong>Allow negative stock</strong><small>Permit usage when on-hand quantity is zero</small></span><input type="checkbox" /></label></div></div><div className="form-actions"><button className="primary-button" type="submit">Save settings</button></div></form></section>
    </>
  );

  const content = page === 'dashboard' ? renderDashboard() : page === 'inventory' ? renderInventory() : page === 'batches' ? renderBatches() : page === 'expiry' ? renderExpiry() : page === 'suppliers' ? renderSuppliers() : page === 'order-list' ? renderOrderList() : page === 'orders' ? renderOrders() : page === 'reports' ? renderReports() : renderSettings();

  return (
    <div className="app-shell">
      <aside className={menuOpen ? 'sidebar open' : 'sidebar'}>
        <div className="brand"><div className="brand-mark">M</div><div><strong>MedStock</strong><span>Clinic inventory</span></div></div>
        <nav>{navItems.map((item) => { const Icon = item.icon; return <button key={item.id} className={page === item.id ? 'nav-item active' : 'nav-item'} onClick={() => navigate(item.id)}><Icon size={19} /><span>{item.label}</span>{item.id === 'expiry' && expiring.length > 0 ? <b>{expiring.length}</b> : item.id === 'order-list' && orderListItems.length > 0 ? <b>{orderListItems.length}</b> : null}</button>; })}</nav>
        <div className="sidebar-footer"><div className="avatar">MC</div><div><strong>{clinicName}</strong><span>Clinic workspace</span></div></div>
      </aside>
      <div className="page-shell">
        <header className="topbar"><button className="icon-button mobile-menu" onClick={() => setMenuOpen(!menuOpen)} aria-label="Toggle menu"><Menu size={21} /></button><div className="topbar-context"><Sparkles size={17} /><span>Live clinic workspace</span></div><div className="topbar-actions"><button className="icon-button" onClick={() => showToast('No new notifications')} aria-label="Notifications"><AlertTriangle size={19} /></button><button className="topbar-user" onClick={async () => { const { error } = await supabase.auth.signOut(); if (error) showToast(error.message); }}><div className="top-avatar">{userName.slice(0, 2).toUpperCase()}</div><span>{userName}</span></button></div></header>
        <main className="page-content">{content}</main>
      </div>
      {modal === 'item' && <Modal title="Add inventory item" onClose={() => setModal(null)}><form className="modal-form" onSubmit={addItem}><div className="form-grid"><label><span>Item name</span><input name="name" required placeholder="e.g. Ibuprofen 200mg" /></label><label><span>SKU / code</span><input name="sku" required placeholder="MED-IBU-200" /></label><label><span>Category</span><select name="category"><option value="">Uncategorized</option>{categories.map((category) => <option value={category.id} key={category.id}>{category.name}</option>)}</select></label><label><span>Preferred supplier</span><select name="supplier"><option value="">Not assigned</option>{suppliers.map((supplier) => <option value={supplier.id} key={supplier.id}>{supplier.name}</option>)}</select></label><label><span>Unit of measure</span><input name="unit" defaultValue="unit" /></label><label><span>Reorder threshold</span><input name="threshold" type="number" min="0" defaultValue="0" /></label></div><label><span>Description</span><textarea name="description" rows={3} /></label><div className="form-actions"><button type="button" className="secondary-button" onClick={() => setModal(null)}>Cancel</button><button type="submit" className="primary-button">Add item</button></div></form></Modal>}
      {modal === 'receive' && <Modal title="Receive stock" onClose={() => setModal(null)}><form className="modal-form" onSubmit={receiveStock}><div className="form-grid"><label><span>Item</span><select name="item" required><option value="">Select item</option>{items.map((item) => <option value={item.id} key={item.id}>{item.name}</option>)}</select></label><label><span>Supplier</span><select name="supplier"><option value="">Not assigned</option>{suppliers.map((supplier) => <option value={supplier.id} key={supplier.id}>{supplier.name}</option>)}</select></label><label><span>Batch / lot number</span><input name="batch" required /></label><label><span>Quantity</span><input name="quantity" type="number" min="0.001" step="0.001" required /></label><label><span>Unit cost</span><input name="cost" type="number" min="0" step="0.01" defaultValue="0" /></label><label><span>Received date</span><input name="received" type="date" defaultValue={new Date().toISOString().slice(0, 10)} /></label><label><span>Expiry date</span><input name="expiry" type="date" /></label></div><label><span>Notes</span><textarea name="notes" rows={3} /></label><div className="form-actions"><button type="button" className="secondary-button" onClick={() => setModal(null)}>Cancel</button><button type="submit" className="primary-button">Receive stock</button></div></form></Modal>}
      {toast && <div className="toast"><span>✓</span>{toast}</div>}
    </div>
  );
}

export default App;
