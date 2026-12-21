import { useState } from 'react'
import { Pencil, Plus } from 'lucide-react'
import {
  api,
  money,
  useLoad,
  useAction,
  useMarket,
  Heading,
  Loading,
  ErrorBox,
  Photo,
  formData,
} from './shared'
import { OrderList } from './Orders'

function NewStore() {
  const { refreshMe } = useMarket()
  const { busy, error, run } = useAction()
  function submit(e) {
    e.preventDefault()
    const fields = formData(e)
    run(async () => {
      await api('/sellers', 'POST', fields)
      await refreshMe()
    })
  }
  return (
    <div className="narrow">
      <Heading>Открыть магазин</Heading>
      <form className="panel stack" onSubmit={submit}>
        <label>
          Название магазина
          <input name="store_name" maxLength={120} required />
        </label>
        <label>
          Описание
          <textarea name="description" maxLength={2000} />
        </label>
        <ErrorBox message={error} />
        <button disabled={busy} className="primary">
          Создать магазин
        </button>
      </form>
    </div>
  )
}

function EditProduct({ product, close, refresh }) {
  const { categories } = useMarket()
  const { busy, error, run } = useAction()
  const stock = useAction()
  const [quantity, setQuantity] = useState(product.quantity)
  const [delta, setDelta] = useState('')
  const editing = Boolean(product.id)
  function save(e) {
    e.preventDefault()
    const form = formData(e)
    const attributes = { ...product.attributes }
    if (form.image_url) attributes.image_url = form.image_url.trim()
    else delete attributes.image_url
    if (Number(form.old_price) > Number(form.price)) attributes.old_price = Number(form.old_price)
    else delete attributes.old_price
    const body = {
      title: form.title,
      description: form.description,
      price: form.price,
      category_id: Number(form.category_id),
      attributes,
      is_active: !!form.is_active,
    }
    if (!editing) body.quantity = Number(form.quantity)
    run(async () => {
      await api('/seller/products' + (editing ? '/' + product.id : ''), editing ? 'PUT' : 'POST', body)
      refresh()
      close()
    })
  }
  function changeStock(e) {
    e.preventDefault()
    stock.run(async () => {
      const row = await api('/seller/products/' + product.id + '/stock', 'POST', {
        delta: Number(delta),
      })
      setQuantity(row.quantity)
      setDelta('')
      refresh()
    })
  }
  return (
    <div className="narrow">
      <button className="textButton" onClick={close}>
        ← К товарам
      </button>
      <form className="panel stack" onSubmit={save}>
        <h2>{editing ? 'Редактировать товар' : 'Новый товар'}</h2>
        <label>
          Название
          <input name="title" maxLength={200} defaultValue={product.title} required />
        </label>
        <label>
          Категория
          <select name="category_id" defaultValue={product.category_id} required>
            {categories.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        </label>
        <div className="fields">
          <label>
            Цена, ₽
            <input
              type="number"
              min="0.01"
              step="0.01"
              max="9999999999.99"
              required
              name="price"
              defaultValue={product.price}
            />
          </label>
          <label>
            Старая цена, ₽
            <input
              type="number"
              min="0.01"
              max="9999999999.99"
              step="0.01"
              name="old_price"
              defaultValue={product.attributes?.old_price}
            />
          </label>
        </div>
        {!editing && (
          <label>
            Остаток, шт.
            <input name="quantity" type="number" min="0" max="1000000000" required />
          </label>
        )}
        <label>
          Ссылка на фото
          <input
            name="image_url"
            placeholder="https://…"
            pattern="https://.+|/images/.+"
            defaultValue={product.attributes?.image_url}
            maxLength={2048}
          />
        </label>
        <label>
          Описание
          <textarea name="description" maxLength={5000} defaultValue={product.description} />
        </label>
        <label className="check">
          <input type="checkbox" name="is_active" defaultChecked={product.is_active ?? true} />{' '}
          Показывать в каталоге
        </label>
        <ErrorBox message={error} />
        <button className="primary" disabled={busy || stock.busy}>
          Сохранить товар
        </button>
      </form>
      {editing && (
        <form className="panel stack" onSubmit={changeStock}>
          <h2>На складе · {quantity} шт.</h2>
          <label>
            Изменение остатка, шт.
            <input
              type="number"
              min={-quantity}
              max="1000000000"
              placeholder="Например, 5 или −2"
              value={delta}
              onChange={(e) => setDelta(e.target.value)}
              required
            />
          </label>
          <ErrorBox message={stock.error} />
          <button className="soft" disabled={busy || stock.busy || !Number(delta)}>
            Изменить остаток
          </button>
        </form>
      )}
    </div>
  )
}

function Inventory() {
  const products = useLoad('/seller/products', { many: true })
  const [edit, setEdit] = useState(null)
  if (edit) return <EditProduct product={edit} close={() => setEdit(null)} refresh={products.refresh} />
  if (!products.data) return <Loading resource={products} />
  return (
    <section className="panel">
      <div className="split">
        <h2>Товары · {products.data.length}</h2>
        <button className="primary" onClick={() => setEdit({})}>
          <Plus size={19} /> Добавить товар
        </button>
      </div>
      {products.data.map((p) => (
        <div className="cartRow" key={p.id}>
          <div className="mini">
            <Photo product={p} />
          </div>
          <div className="grow">
            {p.title}
            <small>
              {p.is_active ? 'В каталоге' : 'Скрыт'} · {p.quantity} шт.
            </small>
          </div>
          <b>{money(p.price)}</b>
          <button className="icon" aria-label={'Изменить ' + p.title} onClick={() => setEdit(p)}>
            <Pencil size={18} />
          </button>
        </div>
      ))}
    </section>
  )
}

export function Seller({ tab }) {
  const { me } = useMarket()
  const revenue = useLoad(me.seller_id ? '/seller/revenue' : null, { poll: 20000 })
  if (!me.seller_id) return <NewStore />
  return (
    <>
      <Heading>{revenue.data?.store_name || 'Мой магазин'}</Heading>
      <div className="sellerBar">
        <div className="tabs">
          <a href="#/seller" className={!tab ? 'active' : ''}>
            Мои товары
          </a>
          <a href="#/seller/orders" className={tab ? 'active' : ''}>
            Заказы
          </a>
        </div>
        {revenue.data && (
          <span>
            Выручка · <strong>{money(revenue.data.revenue)}</strong>
          </span>
        )}
      </div>
      {tab === 'orders' ? <OrderList mode="seller" /> : <Inventory />}
    </>
  )
}
